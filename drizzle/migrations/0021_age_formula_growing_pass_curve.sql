-- 1. Varje pass minuter sparas per dag. Dagens och gårdagens rader får minuterna från den gamla formeln
--    (körs innan movement_formula byts ut nedan).
ALTER TABLE public.movement_day_credits
  ADD COLUMN pass_minutes integer NOT NULL DEFAULT 0 CHECK (pass_minutes >= 0);
UPDATE public.movement_day_credits d
  SET pass_minutes = (SELECT ((d.verified_pass_steps::bigint*1000 + d.pass_gps_meters::bigint*f.minutes_per_km*f.steps_per_minute) / (f.steps_per_minute::bigint*1000))::integer
                      FROM public.movement_formula(d.profile_id) f)
  WHERE d.day >= (now() AT TIME ZONE 'Europe/Stockholm')::date - 1;

-- 2. En formel för varje ålder 8–18 (samma som formulaForAge i src/lib/movement-formula.ts). Bara internt.
CREATE OR REPLACE FUNCTION public.movement_formula(p_child uuid, OUT steps_per_minute integer, OUT minutes_per_km integer, OUT daily_steps_max_minutes integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_s public.daily_screen_time_settings%ROWTYPE; v_age integer := 12;
BEGIN
 SELECT * INTO v_s FROM public.daily_screen_time_settings WHERE child_id=p_child;
 IF v_s.birth_year IS NOT NULL THEN
  v_age := least(18, greatest(8, extract(year FROM now() AT TIME ZONE 'Europe/Stockholm')::integer - v_s.birth_year));
 END IF;
 steps_per_minute := COALESCE(v_s.steps_per_minute, (ARRAY[130,140,150,160,175,190,205,220,235,250,260])[v_age-7]);
 minutes_per_km := COALESCE(v_s.minutes_per_km, CASE WHEN v_age<=11 THEN 3 WHEN v_age<=15 THEN 2 ELSE 1 END);
 daily_steps_max_minutes := COALESCE(v_s.daily_steps_max_minutes, 30);
END $$;
REVOKE ALL ON FUNCTION public.movement_formula(uuid) FROM PUBLIC, anon, authenticated;

-- 3. Ett pass minuter från dess poäng, på en växande kurva (samma som passMinutes i src/lib/movement-formula.ts). Bara internt.
CREATE OR REPLACE FUNCTION public.movement_pass_minutes(p_steps integer, p_meters integer, p_steps_per_minute integer, p_minutes_per_km integer)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=public AS $$
DECLARE v_points double precision;
BEGIN
 IF COALESCE(p_steps_per_minute,0) <= 0 THEN RETURN 0; END IF;
 v_points := (greatest(COALESCE(p_steps,0),0)::double precision*1000
   + greatest(COALESCE(p_meters,0),0)::double precision*greatest(COALESCE(p_minutes_per_km,0),0)*p_steps_per_minute)
  / (p_steps_per_minute::double precision*1000);
 IF v_points <= 0 THEN RETURN 0; END IF;
 IF v_points <= 80 THEN RETURN floor(40*(power(2::double precision, v_points/40)-1) + 1e-9::double precision)::integer; END IF;
 RETURN floor(120 + 4*ln(2::double precision)*(v_points-80) + 1e-9::double precision)::integer;
END $$;
REVOKE ALL ON FUNCTION public.movement_pass_minutes(integer,integer,integer,integer) FROM PUBLIC, anon, authenticated;

-- 4. En dags minuter från rörelse: passens egna minuter plus övriga steg upp till taket. Bara internt.
CREATE OR REPLACE FUNCTION public.movement_day_minutes(p_profile uuid, p_day date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_row public.movement_day_credits%ROWTYPE; v_f record;
BEGIN
 SELECT * INTO v_row FROM public.movement_day_credits WHERE profile_id=p_profile AND day=p_day;
 IF NOT FOUND THEN RETURN 0; END IF;
 SELECT * INTO v_f FROM public.movement_formula(p_profile);
 RETURN v_row.pass_minutes + least(v_f.daily_steps_max_minutes, greatest(0, v_row.daily_steps - v_row.verified_pass_steps) / v_f.steps_per_minute);
END $$;
REVOKE ALL ON FUNCTION public.movement_day_minutes(uuid, date) FROM PUBLIC, anon, authenticated;

-- 5. Pass: samma som 0018, men varje pass får sina minuter för sig från kurvan.
CREATE OR REPLACE FUNCTION public.complete_step_pass(p_id uuid,p_started_at timestamptz,p_ended_at timestamptz,p_day date,p_steps integer,p_distance real,p_active_minutes integer,p_gps_meters integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_earned integer; v_balance integer; v_existing public.completed_activity_passes%ROWTYPE; v_row public.movement_day_credits%ROWTYPE;
 v_seconds bigint; v_verified integer := 0; v_meters integer := 0; v_f record; v_pass_minutes integer := 0; v_challenge_minutes integer; v_challenges jsonb; v_reward jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Profile not found'; END IF;
 IF p_id IS NULL OR p_started_at IS NULL OR p_ended_at IS NULL OR p_day IS NULL OR p_steps IS NULL OR p_distance IS NULL OR p_active_minutes IS NULL OR p_steps<0 OR p_steps>100000 OR p_distance<0 OR p_distance IN ('NaN'::real,'Infinity'::real) OR p_active_minutes<0 OR p_ended_at<p_started_at OR p_ended_at>now()+interval '1 minute'
  OR (p_gps_meters IS NOT NULL AND p_gps_meters NOT BETWEEN 0 AND 200000) THEN RAISE EXCEPTION 'Invalid pass'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text,0));
 SELECT * INTO v_existing FROM public.completed_activity_passes WHERE id=p_id;
 IF FOUND THEN
  IF v_existing.profile_id<>v_profile THEN RAISE EXCEPTION 'Invalid pass owner'; END IF;
  SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
  SELECT COALESCE(sum(r.minutes),0)::integer, COALESCE(jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'minutes',r.minutes)),'[]'::jsonb) INTO v_challenge_minutes, v_challenges
   FROM public.movement_challenge_rewards r JOIN public.movement_challenges m ON m.id=r.challenge_id WHERE r.child_id=v_profile AND r.pass_id=p_id;
  RETURN jsonb_build_object('earned_minutes',v_existing.earned_minutes,'balance',COALESCE(v_balance,0),'challenge_minutes',v_challenge_minutes,'challenges',v_challenges);
 END IF;
 IF EXISTS(SELECT 1 FROM public.completed_activity_passes WHERE profile_id=v_profile AND started_at<p_ended_at AND ended_at>p_started_at) THEN RAISE EXCEPTION 'Pass overlaps a completed pass'; END IF;
 -- Det passet bevisar: högst 2,5 steg per GPS-meter och 4 steg per sekund; sträcka högst 2 m per steg och 7 m/s.
 v_seconds := floor(extract(epoch FROM p_ended_at-p_started_at))::bigint;
 IF p_gps_meters IS NOT NULL THEN
  v_verified := least(p_steps::bigint, floor(p_gps_meters*2.5)::bigint, v_seconds*4)::integer;
  v_meters := least(p_gps_meters::bigint, p_steps::bigint*2, v_seconds*7)::integer;
 END IF;
 -- Passets egna minuter från kurvan: ju fler poäng i samma pass, desto mer ger varje poäng.
 SELECT * INTO v_f FROM public.movement_formula(v_profile);
 v_pass_minutes := public.movement_pass_minutes(v_verified, v_meters, v_f.steps_per_minute, v_f.minutes_per_km);
 INSERT INTO public.movement_day_credits(profile_id,day) VALUES(v_profile,p_day) ON CONFLICT DO NOTHING;
 UPDATE public.movement_day_credits SET pass_steps=pass_steps+p_steps, verified_pass_steps=verified_pass_steps+v_verified, pass_gps_meters=pass_gps_meters+v_meters,
  pass_minutes=pass_minutes+v_pass_minutes
  WHERE profile_id=v_profile AND day=p_day RETURNING * INTO v_row;
 v_earned:=greatest(0,public.movement_day_minutes(v_profile,p_day)-v_row.credited_minutes);
 UPDATE public.movement_day_credits SET credited_minutes=credited_minutes+v_earned WHERE profile_id=v_profile AND day=p_day;
 INSERT INTO public.completed_activity_passes(id,profile_id,started_at,ended_at,steps,earned_minutes,gps_meters,verified_steps,verified_meters)
  VALUES(p_id,v_profile,p_started_at,p_ended_at,p_steps,v_earned,p_gps_meters,v_verified,v_meters);
 INSERT INTO public.activity_logs(user_id,logged_at,steps,distance_meters,active_minutes,screen_time_earned) VALUES(v_profile,p_day,p_steps,p_distance,p_active_minutes,v_earned)
 ON CONFLICT(user_id,logged_at) DO UPDATE SET steps=activity_logs.steps+EXCLUDED.steps,distance_meters=activity_logs.distance_meters+EXCLUDED.distance_meters,active_minutes=activity_logs.active_minutes+EXCLUDED.active_minutes,screen_time_earned=activity_logs.screen_time_earned+EXCLUDED.screen_time_earned;
 INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_earned) ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining RETURNING minutes_remaining INTO v_balance;
 -- Utmaningar som passet klarade ger sina minuter (en gång per dag eller vecka).
 v_reward := public.reward_movement_challenges(v_profile, (p_started_at AT TIME ZONE 'Europe/Stockholm')::date, p_id);
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
 RETURN jsonb_build_object('earned_minutes',v_earned,'balance',v_balance,'verified_steps',v_verified,'gps_meters',v_meters,'pass_minutes',v_pass_minutes,
  'challenge_minutes',(v_reward->>'minutes')::integer,'challenges',v_reward->'challenges');
END $$;
REVOKE ALL ON FUNCTION public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer,integer) TO authenticated;

-- 6. Barnets ålder anges när kontot skapas (samma som 0001 i övrigt; triggern on_auth_user_created finns redan).
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  _role public.user_role;
  _pid uuid;
  _year integer := extract(year FROM now() AT TIME ZONE 'Europe/Stockholm')::integer;
  _birth text := NEW.raw_user_meta_data->>'birth_year';
BEGIN
  _role := CASE WHEN NEW.raw_user_meta_data->>'role' = 'child' THEN 'child'::public.user_role
                WHEN NEW.raw_user_meta_data->>'role' = 'parent' THEN 'parent'::public.user_role
                ELSE NULL END;
  IF _role IS NULL THEN RETURN NEW; END IF;
  INSERT INTO public.profiles (user_id, display_name, role)
  VALUES (NEW.id, COALESCE(NULLIF(NEW.raw_user_meta_data->>'display_name', ''), split_part(NEW.email, '@', 1)), _role)
  ON CONFLICT (user_id) DO NOTHING
  RETURNING id INTO _pid;
  IF _role = 'child' AND _pid IS NOT NULL THEN
    INSERT INTO public.screen_time_balance (user_id, minutes_remaining) VALUES (_pid, 0) ON CONFLICT (user_id) DO NOTHING;
    -- Barnets ålder från registreringen, som födelseår (5–19 år i år). Annat ignoreras; kontot skapas ändå.
    IF _birth ~ '^[0-9]{4}$' THEN
      IF _birth::integer BETWEEN _year - 19 AND _year - 5 THEN
        INSERT INTO public.daily_screen_time_settings (child_id, birth_year) VALUES (_pid, _birth::integer)
        ON CONFLICT (child_id) DO UPDATE SET birth_year = EXCLUDED.birth_year;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

NOTIFY pgrst,'reload schema';
