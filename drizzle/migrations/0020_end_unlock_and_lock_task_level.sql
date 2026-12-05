-- 1. Upplåsningar minns vilka partier de tog minuter från, och när de avslutades i förtid
ALTER TABLE public.screen_time_sessions
  ADD COLUMN consumed_lots jsonb,
  ADD COLUMN ended_at timestamptz,
  ADD COLUMN refunded_minutes integer NOT NULL DEFAULT 0 CHECK (refunded_minutes >= 0);

-- 2. Saldots trigger: samma som 0015, men minuter som ges tillbaka (credit_source 'refund') har redan
--    lagts i sina egna partier av end_screen_time_session, så här görs inget mer för dem.
CREATE OR REPLACE FUNCTION public.screen_time_balance_lots()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
 v_source text := COALESCE(NULLIF(current_setting('gamerun.credit_source', true), ''), 'earned');
 v_delta integer := NEW.minutes_remaining - OLD.minutes_remaining;
 v_cap integer; v_today integer; v_need integer; v_take integer; r record;
BEGIN
 IF v_source = 'refund' THEN RETURN NEW; END IF;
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
REVOKE ALL ON FUNCTION public.screen_time_balance_lots() FROM PUBLIC, anon, authenticated;

-- 3. Upplåsning: samma som 0015, plus consumed_lots (partierna i samma ordning som triggern tar dem).
CREATE OR REPLACE FUNCTION public.redeem_screen_time(p_id uuid, p_device_id uuid, p_minutes integer) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_profile uuid; v_balance integer; v_session public.screen_time_sessions%ROWTYPE; v_active_until timestamptz; v_next_start timestamptz; v_lots jsonb;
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
 SELECT COALESCE(jsonb_agg(jsonb_build_object('lot', x.id, 'minutes', x.take) ORDER BY x.expires_at, x.id), '[]'::jsonb) INTO v_lots
 FROM (SELECT l.id, l.expires_at, LEAST(l.remaining, p_minutes - (sum(l.remaining) OVER (ORDER BY l.expires_at, l.id) - l.remaining))::integer AS take
       FROM public.screen_time_lots l WHERE l.child_id=v_profile AND l.remaining>0) x
 WHERE x.take > 0;
 UPDATE public.screen_time_balance SET minutes_remaining=minutes_remaining-p_minutes,last_updated=now() WHERE user_id=v_profile RETURNING minutes_remaining INTO v_balance;
 INSERT INTO public.screen_time_sessions(id,profile_id,device_id,minutes,expires_at,balance_after,consumed_lots) VALUES(p_id,v_profile,p_device_id,p_minutes,now()+make_interval(mins=>p_minutes),v_balance,v_lots) RETURNING * INTO v_session;
 RETURN to_jsonb(v_session);
END $$;
REVOKE ALL ON FUNCTION public.redeem_screen_time(uuid,uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.redeem_screen_time(uuid,uuid,integer) TO authenticated;

-- 4. Barnet avslutar sin upplåsning i förtid. Oanvända hela minuter går tillbaka till sina egna partier.
CREATE OR REPLACE FUNCTION public.end_screen_time_session(p_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_profile uuid; v_session public.screen_time_sessions%ROWTYPE; v_now timestamptz := now(); v_left integer; v_take integer; v_refund integer := 0; v_balance integer; r record;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id = auth.uid();
 IF v_profile IS NULL OR p_id IS NULL THEN RAISE EXCEPTION 'Invalid session'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text, 0));
 SELECT * INTO v_session FROM public.screen_time_sessions WHERE id = p_id AND profile_id = v_profile FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Session not found'; END IF;
 IF v_session.ended_at IS NULL AND v_session.expires_at > v_now THEN
  -- Hela minuter som inte hann användas (en påbörjad minut räknas som använd).
  v_left := LEAST(v_session.minutes, floor(extract(epoch FROM v_session.expires_at - v_now) / 60)::integer);
  -- Tillbaka till samma partier, de sist tagna först, så att minuterna går ut lika snart som förut.
  FOR r IN SELECT (t.e->>'lot')::bigint AS lot, (t.e->>'minutes')::integer AS minutes
           FROM jsonb_array_elements(COALESCE(v_session.consumed_lots, '[]'::jsonb)) WITH ORDINALITY AS t(e, n) ORDER BY t.n DESC LOOP
   EXIT WHEN v_left <= 0;
   v_take := LEAST(r.minutes, v_left);
   v_left := v_left - v_take;
   UPDATE public.screen_time_lots SET remaining = LEAST(minutes, remaining + v_take)
    WHERE id = r.lot AND child_id = v_profile AND expires_at > v_now;
   IF FOUND THEN v_refund := v_refund + v_take; END IF;
  END LOOP;
  IF v_refund > 0 THEN
   PERFORM set_config('gamerun.credit_source', 'refund', true);
   UPDATE public.screen_time_balance SET minutes_remaining = minutes_remaining + v_refund, last_updated = now() WHERE user_id = v_profile;
   PERFORM set_config('gamerun.credit_source', '', true);
  END IF;
  UPDATE public.screen_time_sessions SET expires_at = v_now, ended_at = v_now, refunded_minutes = v_refund WHERE id = p_id RETURNING * INTO v_session;
 END IF;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id = v_profile;
 RETURN jsonb_build_object('refunded_minutes', v_session.refunded_minutes, 'balance', COALESCE(v_balance, 0), 'ended_at', v_session.ended_at);
END $$;
REVOKE ALL ON FUNCTION public.end_screen_time_session(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.end_screen_time_session(uuid) TO authenticated;

-- 5. Föräldern kan låsa nivån på uppgifter (NULL = barnet väljer själv)
ALTER TABLE public.daily_screen_time_settings
  ADD COLUMN task_level integer CHECK (task_level IS NULL OR task_level BETWEEN 1 AND 3);

CREATE OR REPLACE FUNCTION public.set_task_level(p_child_id uuid, p_level integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF p_level IS NOT NULL AND p_level NOT BETWEEN 1 AND 3 THEN RAISE EXCEPTION 'Invalid level'; END IF;
 INSERT INTO public.daily_screen_time_settings (child_id, task_level, updated_by, updated_at) VALUES (p_child_id, p_level, v_parent, now())
 ON CONFLICT (child_id) DO UPDATE SET task_level = EXCLUDED.task_level, updated_by = EXCLUDED.updated_by, updated_at = now();
 RETURN jsonb_build_object('task_level', p_level);
END $$;
REVOKE ALL ON FUNCTION public.set_task_level(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_task_level(uuid, integer) TO authenticated;

-- 6. Uppgifter: samma som 0017, men när föräldern har låst en nivå sparas bara nya rundor på den nivån.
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
  IF EXISTS (SELECT 1 FROM public.daily_screen_time_settings WHERE child_id=v_profile AND task_level IS NOT NULL AND task_level<>p_level) THEN RAISE EXCEPTION 'Level locked'; END IF;
  v_rate := CASE WHEN EXISTS (SELECT 1 FROM public.daily_screen_time_settings WHERE child_id=v_profile AND p_subject = ANY (boosted_subjects)) THEN 2 ELSE 1 END;
  -- Varje rätt svar ger minuter; inget tak per dag.
  v_earned:=p_correct*v_rate;
  INSERT INTO public.task_rounds(id,profile_id,subject,level,correct,total,started_at,day,earned_minutes,minutes_per_correct) VALUES(p_id,v_profile,p_subject,p_level,p_correct,p_total,p_started_at,v_day,v_earned,v_rate);
  INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_earned) ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining;
 END IF;
 SELECT COALESCE(sum(earned_minutes),0)::integer, COALESCE(sum(earned_minutes / minutes_per_correct),0)::integer INTO v_today, v_answers FROM public.task_rounds WHERE profile_id=v_profile AND day=v_day;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
 RETURN jsonb_build_object('earned_minutes',v_earned,'today_minutes',v_today,'today_answers',v_answers,'balance',COALESCE(v_balance,0));
END $$;
REVOKE ALL ON FUNCTION public.complete_task_round(uuid,text,integer,integer,integer,timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_task_round(uuid,text,integer,integer,integer,timestamptz) TO authenticated;

NOTIFY pgrst,'reload schema';