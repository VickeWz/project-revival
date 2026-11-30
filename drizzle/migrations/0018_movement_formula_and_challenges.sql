-- 1. Förälderns rörelseformel per barn
ALTER TABLE public.daily_screen_time_settings
  ADD COLUMN birth_year integer CHECK (birth_year IS NULL OR birth_year BETWEEN 1990 AND 2100),
  ADD COLUMN steps_per_minute integer CHECK (steps_per_minute IS NULL OR steps_per_minute BETWEEN 50 AND 1000),
  ADD COLUMN minutes_per_km integer CHECK (minutes_per_km IS NULL OR minutes_per_km BETWEEN 0 AND 10),
  ADD COLUMN daily_steps_max_minutes integer CHECK (daily_steps_max_minutes IS NULL OR daily_steps_max_minutes BETWEEN 0 AND 1440);

-- 2. Det passen har bevisat med GPS, per dag och per pass
ALTER TABLE public.movement_day_credits
  ADD COLUMN verified_pass_steps integer NOT NULL DEFAULT 0 CHECK (verified_pass_steps >= 0),
  ADD COLUMN pass_gps_meters integer NOT NULL DEFAULT 0 CHECK (pass_gps_meters >= 0);
ALTER TABLE public.completed_activity_passes
  ADD COLUMN gps_meters integer CHECK (gps_meters IS NULL OR gps_meters >= 0),
  ADD COLUMN verified_steps integer NOT NULL DEFAULT 0 CHECK (verified_steps >= 0),
  ADD COLUMN verified_meters integer NOT NULL DEFAULT 0 CHECK (verified_meters >= 0);

-- 3. Barnets formel (samma regler som src/lib/movement-formula.ts). Bara internt.
CREATE OR REPLACE FUNCTION public.movement_formula(p_child uuid, OUT steps_per_minute integer, OUT minutes_per_km integer, OUT daily_steps_max_minutes integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_s public.daily_screen_time_settings%ROWTYPE; v_age integer;
BEGIN
 SELECT * INTO v_s FROM public.daily_screen_time_settings WHERE child_id=p_child;
 IF v_s.birth_year IS NOT NULL THEN v_age := extract(year FROM now() AT TIME ZONE 'Europe/Stockholm')::integer - v_s.birth_year; END IF;
 steps_per_minute := COALESCE(v_s.steps_per_minute, CASE WHEN v_age IS NULL THEN 200 WHEN v_age<=10 THEN 150 WHEN v_age<=13 THEN 200 ELSE 250 END);
 minutes_per_km := COALESCE(v_s.minutes_per_km, CASE WHEN v_age IS NULL THEN 2 WHEN v_age<=10 THEN 3 WHEN v_age<=13 THEN 2 ELSE 1 END);
 daily_steps_max_minutes := COALESCE(v_s.daily_steps_max_minutes, 30);
END $$;
REVOKE ALL ON FUNCTION public.movement_formula(uuid) FROM PUBLIC, anon, authenticated;

-- 4. En dags minuter från rörelse: bekräftade passteg och GPS-meter, plus övriga steg upp till taket. Bara internt.
CREATE OR REPLACE FUNCTION public.movement_day_minutes(p_profile uuid, p_day date)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_row public.movement_day_credits%ROWTYPE; v_f record;
BEGIN
 SELECT * INTO v_row FROM public.movement_day_credits WHERE profile_id=p_profile AND day=p_day;
 IF NOT FOUND THEN RETURN 0; END IF;
 SELECT * INTO v_f FROM public.movement_formula(p_profile);
 RETURN ((v_row.verified_pass_steps::bigint*1000 + v_row.pass_gps_meters::bigint*v_f.minutes_per_km*v_f.steps_per_minute) / (v_f.steps_per_minute::bigint*1000))::integer
  + least(v_f.daily_steps_max_minutes, greatest(0, v_row.daily_steps - v_row.verified_pass_steps) / v_f.steps_per_minute);
END $$;
REVOKE ALL ON FUNCTION public.movement_day_minutes(uuid, date) FROM PUBLIC, anon, authenticated;

-- 5. Föräldern sparar formeln (NULL = efter ålder, eller taket 30 minuter)
CREATE OR REPLACE FUNCTION public.set_movement_formula(p_child_id uuid, p_birth_year integer, p_steps_per_minute integer, p_minutes_per_km integer, p_daily_steps_max_minutes integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_parent uuid; v_year integer := extract(year FROM now() AT TIME ZONE 'Europe/Stockholm')::integer; v_s public.daily_screen_time_settings%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id=auth.uid() AND role='parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF (p_birth_year IS NOT NULL AND p_birth_year NOT BETWEEN v_year-25 AND v_year-3)
  OR (p_steps_per_minute IS NOT NULL AND p_steps_per_minute NOT BETWEEN 50 AND 1000)
  OR (p_minutes_per_km IS NOT NULL AND p_minutes_per_km NOT BETWEEN 0 AND 10)
  OR (p_daily_steps_max_minutes IS NOT NULL AND p_daily_steps_max_minutes NOT BETWEEN 0 AND 1440) THEN RAISE EXCEPTION 'Invalid movement formula'; END IF;
 INSERT INTO public.daily_screen_time_settings (child_id, birth_year, steps_per_minute, minutes_per_km, daily_steps_max_minutes, updated_by, updated_at)
 VALUES (p_child_id, p_birth_year, p_steps_per_minute, p_minutes_per_km, p_daily_steps_max_minutes, v_parent, now())
 ON CONFLICT (child_id) DO UPDATE SET birth_year=EXCLUDED.birth_year, steps_per_minute=EXCLUDED.steps_per_minute, minutes_per_km=EXCLUDED.minutes_per_km,
  daily_steps_max_minutes=EXCLUDED.daily_steps_max_minutes, updated_by=EXCLUDED.updated_by, updated_at=now()
 RETURNING * INTO v_s;
 RETURN jsonb_build_object('birth_year',v_s.birth_year,'steps_per_minute',v_s.steps_per_minute,'minutes_per_km',v_s.minutes_per_km,'daily_steps_max_minutes',v_s.daily_steps_max_minutes);
END $$;
REVOKE ALL ON FUNCTION public.set_movement_formula(uuid,integer,integer,integer,integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_movement_formula(uuid,integer,integer,integer,integer) TO authenticated;

-- 6. Dagens steg: samma som 0011, men minuterna räknas med barnets formel och taket
CREATE OR REPLACE FUNCTION public.claim_daily_steps(p_day date,p_steps integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date; v_row public.movement_day_credits%ROWTYPE; v_earned integer; v_balance integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL OR p_day IS NULL OR p_day NOT BETWEEN v_day-1 AND v_day OR p_steps IS NULL OR p_steps NOT BETWEEN 0 AND 100000 THEN RAISE EXCEPTION 'Invalid daily steps'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text,0));
 INSERT INTO public.movement_day_credits(profile_id,day) VALUES(v_profile,p_day) ON CONFLICT DO NOTHING;
 UPDATE public.movement_day_credits SET daily_steps=greatest(daily_steps,p_steps) WHERE profile_id=v_profile AND day=p_day RETURNING * INTO v_row;
 v_earned:=greatest(0,public.movement_day_minutes(v_profile,p_day)-v_row.credited_minutes);
 UPDATE public.movement_day_credits SET credited_minutes=credited_minutes+v_earned WHERE profile_id=v_profile AND day=p_day RETURNING * INTO v_row;
 INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_earned) ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining RETURNING minutes_remaining INTO v_balance;
 RETURN jsonb_build_object('earned_minutes',v_earned,'day_minutes',v_row.credited_minutes,'balance',v_balance);
END $$;
REVOKE ALL ON FUNCTION public.claim_daily_steps(date,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.claim_daily_steps(date,integer) TO authenticated;

-- 7. Pass: samma som 0011, plus p_gps_meters. Steg räknas bara så långt GPS-sträckan räcker, och klarade utmaningar ger sina minuter.
-- Den gamla versionen tas bort så att anrop utan p_gps_meters (äldre appar) går till den nya (NULL = ingen GPS).
DROP FUNCTION IF EXISTS public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer);
CREATE OR REPLACE FUNCTION public.complete_step_pass(p_id uuid,p_started_at timestamptz,p_ended_at timestamptz,p_day date,p_steps integer,p_distance real,p_active_minutes integer,p_gps_meters integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_earned integer; v_balance integer; v_existing public.completed_activity_passes%ROWTYPE; v_row public.movement_day_credits%ROWTYPE;
 v_seconds bigint; v_verified integer := 0; v_meters integer := 0; v_challenge_minutes integer; v_challenges jsonb; v_reward jsonb;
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
 INSERT INTO public.movement_day_credits(profile_id,day) VALUES(v_profile,p_day) ON CONFLICT DO NOTHING;
 UPDATE public.movement_day_credits SET pass_steps=pass_steps+p_steps, verified_pass_steps=verified_pass_steps+v_verified, pass_gps_meters=pass_gps_meters+v_meters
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
 RETURN jsonb_build_object('earned_minutes',v_earned,'balance',v_balance,'verified_steps',v_verified,'gps_meters',v_meters,
  'challenge_minutes',(v_reward->>'minutes')::integer,'challenges',v_reward->'challenges');
END $$;
REVOKE ALL ON FUNCTION public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer,integer) TO authenticated;

-- 8. Utmaningar under Rörelse. Räknas bara med GPS-bekräftade meter från pass. Dag = svensk dag, vecka = måndag–söndag.
CREATE TABLE public.movement_challenges (
  id text PRIMARY KEY,
  title text NOT NULL,
  description text NOT NULL DEFAULT '',
  period text NOT NULL CHECK (period IN ('day','week')),
  kind text NOT NULL CHECK (kind IN ('distance','passes','long_pass','streak')),
  target integer NOT NULL CHECK (target > 0),
  min_meters integer NOT NULL DEFAULT 0 CHECK (min_meters >= 0),
  reward_minutes integer NOT NULL CHECK (reward_minutes BETWEEN 1 AND 120),
  sort integer NOT NULL DEFAULT 0,
  active boolean NOT NULL DEFAULT true
);
GRANT SELECT ON public.movement_challenges TO authenticated;
GRANT ALL ON public.movement_challenges TO service_role;
ALTER TABLE public.movement_challenges ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Signed in users read challenges" ON public.movement_challenges FOR SELECT TO authenticated USING (true);
INSERT INTO public.movement_challenges(id,title,description,period,kind,target,min_meters,reward_minutes,sort) VALUES
 ('dag-1km','Dagens kilometer','Rör dig 1 km i pass i dag.','day','distance',1000,0,5,1),
 ('vecka-5km','5 km på en vecka','Gå, jogga eller spring 5 km i pass den här veckan.','week','distance',5000,0,20,2),
 ('vecka-3pass','Tre pass','Gör tre pass på minst 1 km var den här veckan.','week','passes',3,1000,15,3),
 ('tre-dagar','Tre dagar i rad','Rör dig minst 1 km i pass tre dagar i rad.','week','streak',3,1000,15,4),
 ('langpass-3km','Långpass','Rör dig 3 km i ett och samma pass.','week','long_pass',3000,0,15,5),
 ('vecka-10km','10 km på en vecka','Klarar du dubbla? 10 km i pass den här veckan.','week','distance',10000,0,30,6);

CREATE TABLE public.movement_challenge_rewards (
  child_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  challenge_id text NOT NULL REFERENCES public.movement_challenges(id) ON DELETE CASCADE,
  period_start date NOT NULL,
  minutes integer NOT NULL CHECK (minutes >= 0),
  pass_id uuid,
  rewarded_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (child_id, challenge_id, period_start)
);
GRANT SELECT ON public.movement_challenge_rewards TO authenticated;
GRANT ALL ON public.movement_challenge_rewards TO service_role;
ALTER TABLE public.movement_challenge_rewards ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Read own or linked child challenge rewards" ON public.movement_challenge_rewards FOR SELECT TO authenticated
  USING (public.owns_profile(child_id) OR public.is_parent_of_profile(child_id));

-- 9. Längsta raden dagar i följd (med minst p_min GPS-meter i pass) mellan två datum, eventuellt med p_with som extra dag. Bara internt.
CREATE OR REPLACE FUNCTION public.movement_streak(p_child uuid, p_start date, p_end date, p_min integer, p_with date)
RETURNS integer LANGUAGE sql SECURITY DEFINER SET search_path=public AS $$
  WITH ok AS (
    SELECT (p.started_at AT TIME ZONE 'Europe/Stockholm')::date AS d FROM public.completed_activity_passes p
    WHERE p.profile_id=p_child AND (p.started_at AT TIME ZONE 'Europe/Stockholm')::date BETWEEN p_start AND p_end
    GROUP BY 1 HAVING sum(p.verified_meters) >= p_min
    UNION SELECT p_with WHERE p_with IS NOT NULL
  ), numbered AS (SELECT d, d - (row_number() OVER (ORDER BY d))::integer AS grp FROM ok)
  SELECT COALESCE(max(n),0)::integer FROM (SELECT count(*) AS n FROM numbered GROUP BY grp) runs
$$;
REVOKE ALL ON FUNCTION public.movement_streak(uuid,date,date,integer,date) FROM PUBLIC, anon, authenticated;

-- 10. Hur långt barnet har kommit i varje utmaning den dag eller vecka som p_day ligger i (samma regler som src/lib/movement-challenges.ts). Bara internt.
CREATE OR REPLACE FUNCTION public.movement_challenge_progress(p_child uuid, p_day date)
RETURNS TABLE(challenge_id text, period_start date, progress integer, today_meters integer, progress_with_today integer, rewarded boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE c public.movement_challenges%ROWTYPE; v_start date; v_end date; v_today integer;
BEGIN
 SELECT COALESCE(sum(p.verified_meters),0)::integer INTO v_today FROM public.completed_activity_passes p
  WHERE p.profile_id=p_child AND (p.started_at AT TIME ZONE 'Europe/Stockholm')::date=p_day;
 FOR c IN SELECT * FROM public.movement_challenges m WHERE m.active ORDER BY m.sort, m.id LOOP
  v_start := CASE WHEN c.period='day' THEN p_day ELSE p_day - (extract(isodow FROM p_day)::integer - 1) END;
  v_end := CASE WHEN c.period='day' THEN p_day ELSE v_start + 6 END;
  challenge_id := c.id;
  period_start := v_start;
  today_meters := v_today;
  IF c.kind='streak' THEN
   progress := public.movement_streak(p_child, v_start, v_end, c.min_meters, NULL);
   progress_with_today := public.movement_streak(p_child, v_start, v_end, c.min_meters, p_day);
  ELSE
   SELECT (CASE c.kind WHEN 'distance' THEN COALESCE(sum(p.verified_meters),0)
                       WHEN 'passes' THEN count(*) FILTER (WHERE p.verified_meters >= c.min_meters)
                       ELSE COALESCE(max(p.verified_meters),0) END)::integer
     INTO progress FROM public.completed_activity_passes p
    WHERE p.profile_id=p_child AND (p.started_at AT TIME ZONE 'Europe/Stockholm')::date BETWEEN v_start AND v_end;
   progress_with_today := progress;
  END IF;
  rewarded := EXISTS(SELECT 1 FROM public.movement_challenge_rewards r WHERE r.child_id=p_child AND r.challenge_id=c.id AND r.period_start=v_start);
  RETURN NEXT;
 END LOOP;
END $$;
REVOKE ALL ON FUNCTION public.movement_challenge_progress(uuid,date) FROM PUBLIC, anon, authenticated;

-- 11. Ger minuterna för utmaningar som är klara men inte belönade (en gång per dag eller vecka). Anropas av complete_step_pass. Bara internt.
CREATE OR REPLACE FUNCTION public.reward_movement_challenges(p_child uuid, p_day date, p_pass uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v record; v_done jsonb := '[]'::jsonb; v_total integer := 0;
BEGIN
 FOR v IN SELECT g.challenge_id, g.period_start, g.progress, g.rewarded, m.title, m.target, m.reward_minutes
   FROM public.movement_challenge_progress(p_child, p_day) g JOIN public.movement_challenges m ON m.id=g.challenge_id LOOP
  IF NOT v.rewarded AND v.progress >= v.target THEN
   INSERT INTO public.movement_challenge_rewards(child_id,challenge_id,period_start,minutes,pass_id)
    VALUES(p_child,v.challenge_id,v.period_start,v.reward_minutes,p_pass) ON CONFLICT DO NOTHING;
   IF FOUND THEN
    v_total := v_total + v.reward_minutes;
    v_done := v_done || jsonb_build_array(jsonb_build_object('id',v.challenge_id,'title',v.title,'minutes',v.reward_minutes));
   END IF;
  END IF;
 END LOOP;
 IF v_total > 0 THEN
  INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(p_child,v_total)
  ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining;
 END IF;
 RETURN jsonb_build_object('minutes',v_total,'challenges',v_done);
END $$;
REVOKE ALL ON FUNCTION public.reward_movement_challenges(uuid,date,uuid) FROM PUBLIC, anon, authenticated;

-- 12. Barnets utmaningar med dagens och veckans framsteg (appen visar dem under Rörelse och under passet)
CREATE OR REPLACE FUNCTION public.movement_challenges_today()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Profile not found'; END IF;
 RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'description',m.description,'period',m.period,'kind',m.kind,
   'target',m.target,'min_meters',m.min_meters,'reward_minutes',m.reward_minutes,'period_start',g.period_start,'progress',g.progress,
   'today_meters',g.today_meters,'progress_with_today',g.progress_with_today,'rewarded',g.rewarded) ORDER BY m.sort, m.id)
  FROM public.movement_challenge_progress(v_profile, v_day) g JOIN public.movement_challenges m ON m.id=g.challenge_id), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.movement_challenges_today() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.movement_challenges_today() TO authenticated;

NOTIFY pgrst,'reload schema';