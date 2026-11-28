-- 1. Förälderns maxgräns per dag och boostade ämnen
ALTER TABLE public.daily_screen_time_settings
  ADD COLUMN max_daily_minutes integer CHECK (max_daily_minutes IS NULL OR max_daily_minutes IN (60, 120, 180, 240)),
  ADD COLUMN boosted_subjects text[] NOT NULL DEFAULT '{}' CHECK (boosted_subjects <@ ARRAY['matte', 'svenska', 'engelska']::text[]);

CREATE OR REPLACE FUNCTION public.set_max_daily_screen_time(p_child_id uuid, p_minutes integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF p_minutes IS NOT NULL AND p_minutes NOT IN (60, 120, 180, 240) THEN RAISE EXCEPTION 'Invalid max daily screen time'; END IF;
 INSERT INTO public.daily_screen_time_settings (child_id, max_daily_minutes, updated_by, updated_at) VALUES (p_child_id, p_minutes, v_parent, now())
 ON CONFLICT (child_id) DO UPDATE SET max_daily_minutes = EXCLUDED.max_daily_minutes, updated_by = EXCLUDED.updated_by, updated_at = now();
 RETURN jsonb_build_object('max_daily_minutes', p_minutes);
END $$;
REVOKE ALL ON FUNCTION public.set_max_daily_screen_time(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_max_daily_screen_time(uuid, integer) TO authenticated;

CREATE OR REPLACE FUNCTION public.set_task_boosts(p_child_id uuid, p_subjects text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid; v_subjects text[];
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 v_subjects := ARRAY(SELECT DISTINCT s FROM unnest(COALESCE(p_subjects, '{}'::text[])) s ORDER BY s);
 IF NOT (v_subjects <@ ARRAY['matte', 'svenska', 'engelska']::text[]) THEN RAISE EXCEPTION 'Invalid subjects'; END IF;
 INSERT INTO public.daily_screen_time_settings (child_id, boosted_subjects, updated_by, updated_at) VALUES (p_child_id, v_subjects, v_parent, now())
 ON CONFLICT (child_id) DO UPDATE SET boosted_subjects = EXCLUDED.boosted_subjects, updated_by = EXCLUDED.updated_by, updated_at = now();
 RETURN jsonb_build_object('boosted_subjects', to_jsonb(v_subjects));
END $$;
REVOKE ALL ON FUNCTION public.set_task_boosts(uuid, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_task_boosts(uuid, text[]) TO authenticated;

-- 2. Tiden i saldot som partier med utgångstid. Summan av remaining är alltid lika med saldot.
CREATE TABLE public.screen_time_lots (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  child_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  minutes integer NOT NULL CHECK (minutes > 0),
  remaining integer NOT NULL CHECK (remaining >= 0),
  source text NOT NULL CHECK (source IN ('earned', 'gift', 'carryover')),
  earned_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now() + interval '48 hours'
);
CREATE INDEX screen_time_lots_open ON public.screen_time_lots (child_id, expires_at) WHERE remaining > 0;
GRANT SELECT ON public.screen_time_lots TO authenticated;
GRANT ALL ON public.screen_time_lots TO service_role;
ALTER TABLE public.screen_time_lots ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Read own or linked child screen time lots" ON public.screen_time_lots FOR SELECT TO authenticated
  USING (public.owns_profile(child_id) OR public.is_parent_of_profile(child_id));

-- Saldon som finns i dag gäller i 48 timmar från nu och räknas inte mot dagens maxgräns.
INSERT INTO public.screen_time_lots (child_id, minutes, remaining, source)
SELECT user_id, minutes_remaining, minutes_remaining, 'carryover' FROM public.screen_time_balance WHERE minutes_remaining > 0;

-- Varje ändring av saldot går genom partierna. gamerun.credit_source = 'gift' (förälderns tid) eller 'expire' sätts av funktionerna nedan.
CREATE OR REPLACE FUNCTION public.screen_time_balance_lots()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
 v_source text := COALESCE(NULLIF(current_setting('gamerun.credit_source', true), ''), 'earned');
 v_delta integer := NEW.minutes_remaining - OLD.minutes_remaining;
 v_cap integer; v_today integer; v_need integer; v_take integer; r record;
BEGIN
 IF v_delta > 0 THEN
  IF v_source <> 'gift' THEN
   SELECT max_daily_minutes INTO v_cap FROM public.daily_screen_time_settings WHERE child_id = NEW.user_id;
   IF v_cap IS NOT NULL THEN
    SELECT COALESCE(sum(minutes), 0) INTO v_today FROM public.screen_time_lots
     WHERE child_id = NEW.user_id AND source = 'earned'
       AND earned_at >= ((now() AT TIME ZONE 'Europe/Stockholm')::date::timestamp AT TIME ZONE 'Europe/Stockholm');
    v_delta := LEAST(v_delta, GREATEST(0, v_cap - v_today));
    NEW.minutes_remaining := OLD.minutes_remaining + v_delta;
   END IF;
  END IF;
  IF v_delta > 0 THEN
   INSERT INTO public.screen_time_lots (child_id, minutes, remaining, source)
   VALUES (NEW.user_id, v_delta, v_delta, CASE WHEN v_source = 'gift' THEN 'gift' ELSE 'earned' END);
  END IF;
 ELSIF v_delta < 0 AND v_source <> 'expire' THEN
  v_need := -v_delta;
  FOR r IN SELECT id, remaining FROM public.screen_time_lots
           WHERE child_id = NEW.user_id AND remaining > 0 ORDER BY expires_at, id FOR UPDATE LOOP
   EXIT WHEN v_need <= 0;
   v_take := LEAST(r.remaining, v_need);
   UPDATE public.screen_time_lots SET remaining = remaining - v_take WHERE id = r.id;
   v_need := v_need - v_take;
  END LOOP;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER screen_time_balance_lots BEFORE UPDATE OF minutes_remaining ON public.screen_time_balance
  FOR EACH ROW EXECUTE FUNCTION public.screen_time_balance_lots();

CREATE OR REPLACE FUNCTION public.screen_time_balance_first_lot()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
 IF NEW.minutes_remaining > 0 THEN
  INSERT INTO public.screen_time_lots (child_id, minutes, remaining, source)
  VALUES (NEW.user_id, NEW.minutes_remaining, NEW.minutes_remaining,
          CASE WHEN current_setting('gamerun.credit_source', true) = 'gift' THEN 'gift' ELSE 'earned' END);
 END IF;
 RETURN NULL;
END $$;
CREATE TRIGGER screen_time_balance_first_lot AFTER INSERT ON public.screen_time_balance
  FOR EACH ROW EXECUTE FUNCTION public.screen_time_balance_first_lot();
REVOKE ALL ON FUNCTION public.screen_time_balance_lots() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.screen_time_balance_first_lot() FROM PUBLIC, anon, authenticated;

-- Tar bort tid som är äldre än 48 timmar (bara internt).
CREATE OR REPLACE FUNCTION public.expire_screen_time(p_child uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_expired integer;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_child::text, 0));
 SELECT COALESCE(sum(remaining), 0) INTO v_expired FROM public.screen_time_lots
  WHERE child_id = p_child AND remaining > 0 AND expires_at <= now();
 IF v_expired > 0 THEN
  UPDATE public.screen_time_lots SET remaining = 0 WHERE child_id = p_child AND remaining > 0 AND expires_at <= now();
  PERFORM set_config('gamerun.credit_source', 'expire', true);
  UPDATE public.screen_time_balance SET minutes_remaining = GREATEST(0, minutes_remaining - v_expired), last_updated = now() WHERE user_id = p_child;
  PERFORM set_config('gamerun.credit_source', '', true);
 END IF;
 RETURN v_expired;
END $$;
REVOKE ALL ON FUNCTION public.expire_screen_time(uuid) FROM PUBLIC, anon, authenticated;

-- 3. Förälderns tid går förbi maxgränsen (samma som 0005, plus set_config före saldot).
CREATE OR REPLACE FUNCTION public.grant_screen_time(p_id uuid,p_child_id uuid,p_minutes integer,p_request_id uuid DEFAULT NULL) RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid; v_grant public.screen_time_grants%ROWTYPE; v_request public.screen_time_requests%ROWTYPE; v_balance integer;
BEGIN
 IF auth.uid() IS NULL OR p_id IS NULL OR p_child_id IS NULL OR p_minutes IS NULL OR p_minutes < 1 OR p_minutes > 180 THEN RAISE EXCEPTION 'Invalid grant'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id=auth.uid();
 IF NOT EXISTS(SELECT 1 FROM public.parent_child_links WHERE parent_id=v_parent AND child_id=p_child_id) THEN RAISE EXCEPTION 'Linked parent required'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_child_id::text,0));
 SELECT * INTO v_grant FROM public.screen_time_grants WHERE id=p_id;
 IF FOUND THEN
  IF v_grant.parent_id<>v_parent OR v_grant.child_id<>p_child_id OR v_grant.minutes<>p_minutes OR v_grant.request_id IS DISTINCT FROM p_request_id THEN RAISE EXCEPTION 'Grant mismatch'; END IF;
  SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=p_child_id; RETURN v_balance;
 END IF;
 IF p_request_id IS NOT NULL THEN
  SELECT * INTO v_request FROM public.screen_time_requests WHERE id=p_request_id FOR UPDATE;
  IF NOT FOUND OR v_request.parent_id<>v_parent OR v_request.child_id<>p_child_id OR v_request.status<>'pending' THEN RAISE EXCEPTION 'Invalid request'; END IF;
  UPDATE public.screen_time_requests SET status='accepted',responded_at=now() WHERE id=p_request_id;
 END IF;
 INSERT INTO public.screen_time_grants VALUES(p_id,v_parent,p_child_id,p_minutes,p_request_id,now());
 PERFORM set_config('gamerun.credit_source', 'gift', true);
 INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(p_child_id,p_minutes) ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining,last_updated=now() RETURNING minutes_remaining INTO v_balance;
 PERFORM set_config('gamerun.credit_source', '', true);
 RETURN v_balance;
END $$;
REVOKE ALL ON FUNCTION public.grant_screen_time(uuid,uuid,integer,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.grant_screen_time(uuid,uuid,integer,uuid) TO authenticated;

-- 4. Uppgifter: boostade ämnen ger 2 min per rätt svar, högst 20 rätta svar per dag (samma som 0011 i övrigt).
ALTER TABLE public.task_rounds ADD COLUMN minutes_per_correct integer NOT NULL DEFAULT 1 CHECK (minutes_per_correct IN (1, 2));
ALTER TABLE public.task_rounds DROP CONSTRAINT IF EXISTS task_rounds_earned_minutes_check;
ALTER TABLE public.task_rounds ADD CONSTRAINT task_rounds_earned_minutes_check CHECK (earned_minutes BETWEEN 0 AND 10);

CREATE OR REPLACE FUNCTION public.complete_task_round(p_id uuid,p_subject text,p_level integer,p_correct integer,p_total integer,p_started_at timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_existing public.task_rounds%ROWTYPE; v_answers integer; v_today integer; v_rate integer; v_earned integer; v_balance integer; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL OR p_id IS NULL OR p_subject IS NULL OR p_subject NOT IN ('matte','svenska','engelska') OR p_level IS NULL OR p_level NOT BETWEEN 1 AND 3 OR p_correct IS NULL OR p_correct NOT BETWEEN 0 AND 5 OR p_total IS NULL OR p_total<>5 OR p_started_at IS NULL OR p_started_at>now()+interval '1 minute' THEN RAISE EXCEPTION 'Invalid task round'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text,0));
 SELECT * INTO v_existing FROM public.task_rounds WHERE id=p_id;
 IF FOUND THEN
  IF v_existing.profile_id<>v_profile OR v_existing.subject<>p_subject OR v_existing.level<>p_level OR v_existing.correct<>p_correct OR v_existing.total<>p_total OR v_existing.started_at<>p_started_at THEN RAISE EXCEPTION 'Task round mismatch'; END IF;
  v_earned:=v_existing.earned_minutes;
 ELSE
  v_rate := CASE WHEN EXISTS (SELECT 1 FROM public.daily_screen_time_settings WHERE child_id=v_profile AND p_subject = ANY (boosted_subjects)) THEN 2 ELSE 1 END;
  SELECT COALESCE(sum(earned_minutes / minutes_per_correct),0)::integer INTO v_answers FROM public.task_rounds WHERE profile_id=v_profile AND day=v_day;
  v_earned:=greatest(0,least(p_correct,20-v_answers))*v_rate;
  INSERT INTO public.task_rounds(id,profile_id,subject,level,correct,total,started_at,day,earned_minutes,minutes_per_correct) VALUES(p_id,v_profile,p_subject,p_level,p_correct,p_total,p_started_at,v_day,v_earned,v_rate);
  INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_earned) ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining;
 END IF;
 SELECT COALESCE(sum(earned_minutes),0)::integer, COALESCE(sum(earned_minutes / minutes_per_correct),0)::integer INTO v_today, v_answers FROM public.task_rounds WHERE profile_id=v_profile AND day=v_day;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
 RETURN jsonb_build_object('earned_minutes',v_earned,'today_minutes',v_today,'today_answers',v_answers,'balance',COALESCE(v_balance,0));
END $$;
REVOKE ALL ON FUNCTION public.complete_task_round(uuid,text,integer,integer,integer,timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_task_round(uuid,text,integer,integer,integer,timestamptz) TO authenticated;

-- 5. Grundtiden sparar det som faktiskt gavs (maxgränsen kan ge mindre), annars samma som 0012.
CREATE OR REPLACE FUNCTION public.settle_daily_screen_time(p_child uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
 v_today date := (now() AT TIME ZONE 'Europe/Stockholm')::date;
 v_row public.daily_screen_time_credits%ROWTYPE;
 v_last public.daily_screen_time_credits%ROWTYPE;
 v_minutes integer; v_used integer; v_balance integer; v_before integer; v_expired integer := 0; v_granted integer := 0;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_child::text, 0));
 SELECT * INTO v_row FROM public.daily_screen_time_credits WHERE child_id = p_child AND day = v_today;
 IF NOT FOUND THEN
  SELECT * INTO v_last FROM public.daily_screen_time_credits WHERE child_id = p_child AND day < v_today ORDER BY day DESC LIMIT 1;
  IF FOUND AND v_last.minutes > 0 THEN
   SELECT COALESCE(SUM(minutes), 0) INTO v_used FROM public.screen_time_sessions
    WHERE profile_id = p_child AND started_at >= v_last.granted_at
      AND started_at < ((v_last.day + 1)::timestamp AT TIME ZONE 'Europe/Stockholm');
   SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id = p_child FOR UPDATE;
   v_expired := LEAST(GREATEST(0, v_last.minutes - v_used), GREATEST(0, COALESCE(v_balance, 0)));
   IF v_expired > 0 THEN
    UPDATE public.screen_time_balance SET minutes_remaining = minutes_remaining - v_expired, last_updated = now() WHERE user_id = p_child;
   END IF;
   UPDATE public.daily_screen_time_credits SET expired_minutes = v_expired WHERE child_id = p_child AND day = v_last.day;
  END IF;
  v_minutes := COALESCE((SELECT minutes FROM public.daily_screen_time_settings WHERE child_id = p_child), 0);
  IF v_minutes > 0 THEN
   SELECT COALESCE((SELECT minutes_remaining FROM public.screen_time_balance WHERE user_id = p_child), 0) INTO v_before;
   INSERT INTO public.screen_time_balance (user_id, minutes_remaining) VALUES (p_child, v_minutes)
   ON CONFLICT (user_id) DO UPDATE SET minutes_remaining = screen_time_balance.minutes_remaining + EXCLUDED.minutes_remaining, last_updated = now()
   RETURNING minutes_remaining INTO v_balance;
   v_granted := GREATEST(0, v_balance - v_before);
  END IF;
  INSERT INTO public.daily_screen_time_credits (child_id, day, minutes) VALUES (p_child, v_today, v_granted) RETURNING * INTO v_row;
 END IF;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id = p_child;
 RETURN jsonb_build_object('day', v_today, 'day_minutes', v_row.minutes, 'granted_minutes', v_granted, 'expired_minutes', v_expired, 'balance', COALESCE(v_balance, 0));
END $$;
REVOKE ALL ON FUNCTION public.settle_daily_screen_time(uuid) FROM PUBLIC, anon, authenticated;

-- 6. Hämtningen tar först bort tid äldre än 48 timmar och berättar vad som gäller i dag.
CREATE OR REPLACE FUNCTION public.claim_daily_screen_time(p_child_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_old integer; v_result jsonb; v_max integer; v_today integer; v_next_at timestamptz; v_next_minutes integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF p_child_id IS NULL
    OR NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = p_child_id AND role = 'child')
    OR NOT (public.owns_profile(p_child_id) OR public.is_parent_of_profile(p_child_id)) THEN
  RAISE EXCEPTION 'Not allowed';
 END IF;
 v_old := public.expire_screen_time(p_child_id);
 v_result := public.settle_daily_screen_time(p_child_id);
 SELECT max_daily_minutes INTO v_max FROM public.daily_screen_time_settings WHERE child_id = p_child_id;
 SELECT COALESCE(sum(minutes), 0) INTO v_today FROM public.screen_time_lots
  WHERE child_id = p_child_id AND source = 'earned'
    AND earned_at >= ((now() AT TIME ZONE 'Europe/Stockholm')::date::timestamp AT TIME ZONE 'Europe/Stockholm');
 SELECT expires_at, remaining INTO v_next_at, v_next_minutes FROM public.screen_time_lots
  WHERE child_id = p_child_id AND remaining > 0 ORDER BY expires_at, id LIMIT 1;
 RETURN v_result || jsonb_build_object('expired_old_minutes', v_old, 'max_daily_minutes', v_max, 'received_today', v_today,
   'next_expiry_at', v_next_at, 'next_expiry_minutes', COALESCE(v_next_minutes, 0));
END $$;
REVOKE ALL ON FUNCTION public.claim_daily_screen_time(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_daily_screen_time(uuid) TO authenticated;

-- 7. Föräldern ändrar grundtiden: dagens rad sparar det som faktiskt gavs, annars samma som 0012.
CREATE OR REPLACE FUNCTION public.set_daily_screen_time(p_child_id uuid, p_minutes integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
 v_parent uuid;
 v_today date := (now() AT TIME ZONE 'Europe/Stockholm')::date;
 v_row public.daily_screen_time_credits%ROWTYPE;
 v_used integer; v_balance integer; v_after integer; v_change integer := 0;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF p_minutes IS NULL OR p_minutes NOT IN (0, 60, 120, 180) THEN RAISE EXCEPTION 'Invalid daily screen time'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_child_id::text, 0));
 INSERT INTO public.daily_screen_time_settings (child_id, minutes, updated_by, updated_at) VALUES (p_child_id, p_minutes, v_parent, now())
 ON CONFLICT (child_id) DO UPDATE SET minutes = EXCLUDED.minutes, updated_by = EXCLUDED.updated_by, updated_at = now();
 SELECT * INTO v_row FROM public.daily_screen_time_credits WHERE child_id = p_child_id AND day = v_today FOR UPDATE;
 IF FOUND AND v_row.minutes <> p_minutes THEN
  SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id = p_child_id FOR UPDATE;
  IF p_minutes > v_row.minutes THEN
   v_change := p_minutes - v_row.minutes;
  ELSE
   SELECT COALESCE(SUM(minutes), 0) INTO v_used FROM public.screen_time_sessions
    WHERE profile_id = p_child_id AND started_at >= v_row.granted_at;
   v_change := -LEAST(v_row.minutes - p_minutes, GREATEST(0, v_row.minutes - v_used), GREATEST(0, COALESCE(v_balance, 0)));
  END IF;
  IF v_change <> 0 THEN
   INSERT INTO public.screen_time_balance (user_id, minutes_remaining) VALUES (p_child_id, GREATEST(0, v_change))
   ON CONFLICT (user_id) DO UPDATE SET minutes_remaining = screen_time_balance.minutes_remaining + v_change, last_updated = now()
   RETURNING minutes_remaining INTO v_after;
   v_change := v_after - COALESCE(v_balance, 0);
   UPDATE public.daily_screen_time_credits SET minutes = GREATEST(0, v_row.minutes + v_change) WHERE child_id = p_child_id AND day = v_today;
  END IF;
 END IF;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id = p_child_id;
 RETURN jsonb_build_object('minutes', p_minutes, 'today_change', v_change, 'balance', COALESCE(v_balance, 0));
END $$;
REVOKE ALL ON FUNCTION public.set_daily_screen_time(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_daily_screen_time(uuid, integer) TO authenticated;

-- 8. Upplåsning tar först bort tid äldre än 48 timmar och fungerar bara på barnets kopplade telefon (samma som 0014 i övrigt).
CREATE OR REPLACE FUNCTION public.redeem_screen_time(p_id uuid, p_device_id uuid, p_minutes integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_profile uuid; v_balance integer; v_session public.screen_time_sessions%ROWTYPE; v_active_until timestamptz; v_next_start timestamptz;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL OR p_id IS NULL OR p_device_id IS NULL OR p_minutes IS NULL OR p_minutes<1 OR p_minutes>180 THEN RAISE EXCEPTION 'Invalid activation'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text,0));
 SELECT * INTO v_session FROM public.screen_time_sessions WHERE id=p_id;
 IF FOUND THEN
  IF v_session.profile_id<>v_profile OR v_session.device_id<>p_device_id OR v_session.minutes<>p_minutes THEN RAISE EXCEPTION 'Session mismatch'; END IF;
  RETURN to_jsonb(v_session);
 END IF;
 IF EXISTS(SELECT 1 FROM public.screen_time_sessions WHERE profile_id=v_profile AND expires_at>now()) THEN RAISE EXCEPTION 'Session already active'; END IF;
 SELECT b.active_until, b.next_start INTO v_active_until, v_next_start FROM public.child_downtime_bounds(v_profile, now()) b;
 IF v_active_until IS NOT NULL THEN RAISE EXCEPTION 'Downtime active'; END IF;
 IF v_next_start IS NOT NULL AND v_next_start < now() + make_interval(mins => p_minutes) THEN RAISE EXCEPTION 'Ends in downtime'; END IF;
 IF EXISTS (SELECT 1 FROM public.child_devices WHERE child_id=v_profile AND device_id<>p_device_id) THEN RAISE EXCEPTION 'Device not bound'; END IF;
 PERFORM public.expire_screen_time(v_profile);
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile FOR UPDATE;
 IF v_balance IS NULL OR v_balance<p_minutes THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
 UPDATE public.screen_time_balance SET minutes_remaining=minutes_remaining-p_minutes,last_updated=now() WHERE user_id=v_profile RETURNING minutes_remaining INTO v_balance;
 INSERT INTO public.screen_time_sessions(id,profile_id,device_id,minutes,expires_at,balance_after) VALUES(p_id,v_profile,p_device_id,p_minutes,now()+make_interval(mins=>p_minutes),v_balance) RETURNING * INTO v_session;
 RETURN to_jsonb(v_session);
END $$;
REVOKE ALL ON FUNCTION public.redeem_screen_time(uuid,uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.redeem_screen_time(uuid,uuid,integer) TO authenticated;

-- 9. Ett barnkonto per telefon och en telefon per barnkonto.
CREATE TABLE public.child_devices (
  child_id uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  device_id uuid NOT NULL UNIQUE,
  platform text NOT NULL CHECK (platform IN ('ios', 'android')),
  bound_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.child_devices TO authenticated;
GRANT ALL ON public.child_devices TO service_role;
ALTER TABLE public.child_devices ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Read own or linked child device" ON public.child_devices FOR SELECT TO authenticated
  USING (public.owns_profile(child_id) OR public.is_parent_of_profile(child_id));

CREATE OR REPLACE FUNCTION public.bind_child_device(p_device_id uuid, p_platform text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_child uuid; v_row public.child_devices%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 IF p_device_id IS NULL OR p_platform IS NULL OR p_platform NOT IN ('ios', 'android') THEN RAISE EXCEPTION 'Invalid device'; END IF;
 SELECT id INTO v_child FROM public.profiles WHERE user_id = auth.uid() AND role = 'child';
 IF v_child IS NULL THEN RETURN jsonb_build_object('status', 'not_child'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_device_id::text, 2));
 SELECT * INTO v_row FROM public.child_devices WHERE child_id = v_child FOR UPDATE;
 IF FOUND THEN
  IF v_row.device_id = p_device_id THEN
   UPDATE public.child_devices SET last_seen_at = now(), platform = p_platform WHERE child_id = v_child;
   RETURN jsonb_build_object('status', 'ok');
  END IF;
  RETURN jsonb_build_object('status', 'other_device');
 END IF;
 IF EXISTS (SELECT 1 FROM public.child_devices WHERE device_id = p_device_id) THEN
  RETURN jsonb_build_object('status', 'device_taken');
 END IF;
 INSERT INTO public.child_devices (child_id, device_id, platform) VALUES (v_child, p_device_id, p_platform);
 RETURN jsonb_build_object('status', 'ok');
END $$;
REVOKE ALL ON FUNCTION public.bind_child_device(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.bind_child_device(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.release_child_device(p_child_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 DELETE FROM public.child_devices WHERE child_id = p_child_id;
 RETURN jsonb_build_object('status', 'released');
END $$;
REVOKE ALL ON FUNCTION public.release_child_device(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.release_child_device(uuid) TO authenticated;