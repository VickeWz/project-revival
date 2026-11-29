-- Uppgifter: varje rätt svar ger minuter, utan gränsen på 20 rätta svar per dag (samma som 0015 i övrigt).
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