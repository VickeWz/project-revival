-- Utmaningar: en klarad utmaning ger sina minuter först när barnet trycker på Hämta, senast 48 timmar efter att den klarades.

-- 1) När minuterna hämtades. Rader som redan finns har fått sina minuter och räknas som hämtade.
ALTER TABLE public.movement_challenge_rewards ADD COLUMN claimed_at timestamptz DEFAULT now();
ALTER TABLE public.movement_challenge_rewards ALTER COLUMN claimed_at DROP DEFAULT;
CREATE INDEX movement_challenge_rewards_unclaimed ON public.movement_challenge_rewards (child_id) WHERE claimed_at IS NULL;

-- 2) Ett pass som klarar en utmaning sparar den som klar, men ger inga minuter än. Bara internt.
CREATE OR REPLACE FUNCTION public.reward_movement_challenges(p_child uuid, p_day date, p_pass uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v record; v_done jsonb := '[]'::jsonb;
BEGIN
 FOR v IN SELECT g.challenge_id, g.period_start, g.progress, g.rewarded, m.title, m.target, m.reward_minutes
   FROM public.movement_challenge_progress(p_child, p_day) g JOIN public.movement_challenges m ON m.id=g.challenge_id LOOP
  IF NOT v.rewarded AND v.progress >= v.target THEN
   INSERT INTO public.movement_challenge_rewards(child_id,challenge_id,period_start,minutes,pass_id,claimed_at)
    VALUES(p_child,v.challenge_id,v.period_start,v.reward_minutes,p_pass,NULL) ON CONFLICT DO NOTHING;
   IF FOUND THEN
    v_done := v_done || jsonb_build_array(jsonb_build_object('id',v.challenge_id,'title',v.title,'minutes',v.reward_minutes,
      'period_start',v.period_start,'claim',true));
   END IF;
  END IF;
 END LOOP;
 RETURN jsonb_build_object('minutes',0,'challenges',v_done);
END $$;
REVOKE ALL ON FUNCTION public.reward_movement_challenges(uuid,date,uuid) FROM PUBLIC, anon, authenticated;

-- 3) complete_step_pass som förut, men ett sparat pass som skickas igen säger också att utmaningarna ska hämtas.
CREATE OR REPLACE FUNCTION public.complete_step_pass(p_id uuid,p_started_at timestamptz,p_ended_at timestamptz,p_day date,p_steps integer,p_distance real,p_active_minutes integer,p_gps_meters integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_earned integer; v_balance integer; v_existing public.completed_activity_passes%ROWTYPE; v_row public.movement_day_credits%ROWTYPE;
 v_seconds bigint; v_verified integer := 0; v_meters integer := 0; v_f record; v_pass_minutes integer := 0; v_challenges jsonb; v_reward jsonb;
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
  SELECT COALESCE(jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'minutes',r.minutes,'period_start',r.period_start,'claim',true)),'[]'::jsonb) INTO v_challenges
   FROM public.movement_challenge_rewards r JOIN public.movement_challenges m ON m.id=r.challenge_id WHERE r.child_id=v_profile AND r.pass_id=p_id;
  RETURN jsonb_build_object('earned_minutes',v_existing.earned_minutes,'balance',COALESCE(v_balance,0),'challenge_minutes',0,'challenges',v_challenges);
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
 -- Utmaningar som passet klarade sparas som klara; barnet hämtar minuterna själv.
 v_reward := public.reward_movement_challenges(v_profile, (p_started_at AT TIME ZONE 'Europe/Stockholm')::date, p_id);
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
 RETURN jsonb_build_object('earned_minutes',v_earned,'balance',v_balance,'verified_steps',v_verified,'gps_meters',v_meters,'pass_minutes',v_pass_minutes,
  'challenge_minutes',0,'challenges',v_reward->'challenges');
END $$;
REVOKE ALL ON FUNCTION public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.complete_step_pass(uuid,timestamptz,timestamptz,date,integer,real,integer,integer) TO authenticated;

-- 4) Klarade utmaningar som väntar på att hämtas (inom 48 timmar), också från igår och förra veckan.
CREATE OR REPLACE FUNCTION public.movement_challenge_claims()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Profile not found'; END IF;
 RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'period',m.period,'period_start',r.period_start,
   'minutes',r.minutes,'completed_at',r.rewarded_at,'expires_at',r.rewarded_at + interval '48 hours') ORDER BY r.rewarded_at, m.sort, m.id)
  FROM public.movement_challenge_rewards r JOIN public.movement_challenges m ON m.id=r.challenge_id
  WHERE r.child_id=v_profile AND r.claimed_at IS NULL AND r.rewarded_at > now() - interval '48 hours'), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.movement_challenge_claims() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.movement_challenge_claims() TO authenticated;

-- 5) Hämta: ger minuterna en gång. Att trycka igen ger samma svar utan nya minuter. Föräldrarnas max per dag gäller som för all annan tid.
CREATE OR REPLACE FUNCTION public.claim_movement_challenge(p_challenge_id text, p_period_start date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_row public.movement_challenge_rewards%ROWTYPE; v_before integer; v_after integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Profile not found'; END IF;
 IF p_challenge_id IS NULL OR p_period_start IS NULL THEN RAISE EXCEPTION 'Invalid claim'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text,0));
 SELECT * INTO v_row FROM public.movement_challenge_rewards
  WHERE child_id=v_profile AND challenge_id=p_challenge_id AND period_start=p_period_start FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Challenge not completed'; END IF;
 SELECT COALESCE(minutes_remaining,0) INTO v_before FROM public.screen_time_balance WHERE user_id=v_profile;
 v_before := COALESCE(v_before,0);
 IF v_row.claimed_at IS NOT NULL THEN
  RETURN jsonb_build_object('minutes',v_row.minutes,'added',0,'already',true,'balance',v_before);
 END IF;
 IF v_row.rewarded_at <= now() - interval '48 hours' THEN RAISE EXCEPTION 'Claim expired'; END IF;
 UPDATE public.movement_challenge_rewards SET claimed_at=now()
  WHERE child_id=v_profile AND challenge_id=p_challenge_id AND period_start=p_period_start;
 IF v_row.minutes > 0 THEN
  INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_row.minutes)
  ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining;
 END IF;
 SELECT minutes_remaining INTO v_after FROM public.screen_time_balance WHERE user_id=v_profile;
 v_after := COALESCE(v_after,0);
 RETURN jsonb_build_object('minutes',v_row.minutes,'added',greatest(0,v_after-v_before),'already',false,'balance',v_after);
END $$;
REVOKE ALL ON FUNCTION public.claim_movement_challenge(text,date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.claim_movement_challenge(text,date) TO authenticated;

-- 6) Dagens och veckans utmaningar som förut, och om minuterna är hämtade eller kan hämtas.
CREATE OR REPLACE FUNCTION public.movement_challenges_today()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Profile not found'; END IF;
 RETURN COALESCE((SELECT jsonb_agg(jsonb_build_object('id',m.id,'title',m.title,'description',m.description,'period',m.period,'kind',m.kind,
   'target',m.target,'min_meters',m.min_meters,'reward_minutes',m.reward_minutes,'period_start',g.period_start,'progress',g.progress,
   'today_meters',g.today_meters,'progress_with_today',g.progress_with_today,'rewarded',g.rewarded,
   'claimed',r.claimed_at IS NOT NULL,
   'claimable',r.child_id IS NOT NULL AND r.claimed_at IS NULL AND r.rewarded_at > now() - interval '48 hours',
   'claim_expires_at',CASE WHEN r.child_id IS NOT NULL AND r.claimed_at IS NULL THEN r.rewarded_at + interval '48 hours' END) ORDER BY m.sort, m.id)
  FROM public.movement_challenge_progress(v_profile, v_day) g JOIN public.movement_challenges m ON m.id=g.challenge_id
  LEFT JOIN public.movement_challenge_rewards r ON r.child_id=v_profile AND r.challenge_id=g.challenge_id AND r.period_start=g.period_start), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.movement_challenges_today() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.movement_challenges_today() TO authenticated;

NOTIFY pgrst,'reload schema';