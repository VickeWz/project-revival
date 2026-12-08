-- IQ-träning: frågesport som ett fjärde ämne i uppgifterna, och minnesträning med egen belöning.

-- 1) Frågesport sparas som en vanlig uppgiftsrunda med ämnet 'fragesport' (5 frågor, 1 min per rätt svar, kan boostas).
DO $$
DECLARE c record;
BEGIN
 FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = 'public.task_rounds'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ILIKE '%subject%' LOOP
  EXECUTE format('ALTER TABLE public.task_rounds DROP CONSTRAINT %I', c.conname);
 END LOOP;
 FOR c IN SELECT conname FROM pg_constraint WHERE conrelid = 'public.daily_screen_time_settings'::regclass AND contype = 'c' AND pg_get_constraintdef(oid) ILIKE '%boosted_subjects%' LOOP
  EXECUTE format('ALTER TABLE public.daily_screen_time_settings DROP CONSTRAINT %I', c.conname);
 END LOOP;
END $$;
ALTER TABLE public.task_rounds ADD CONSTRAINT task_rounds_subject_check CHECK (subject IN ('matte','svenska','engelska','fragesport'));
ALTER TABLE public.daily_screen_time_settings ADD CONSTRAINT daily_screen_time_settings_boosted_subjects_check CHECK (boosted_subjects <@ ARRAY['matte','svenska','engelska','fragesport']::text[]);

CREATE OR REPLACE FUNCTION public.complete_task_round(p_id uuid,p_subject text,p_level integer,p_correct integer,p_total integer,p_started_at timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_existing public.task_rounds%ROWTYPE; v_answers integer; v_today integer; v_rate integer; v_earned integer; v_balance integer; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL OR p_id IS NULL OR p_subject IS NULL OR p_subject NOT IN ('matte','svenska','engelska','fragesport') OR p_level IS NULL OR p_level NOT BETWEEN 1 AND 3 OR p_correct IS NULL OR p_correct NOT BETWEEN 0 AND 5 OR p_total IS NULL OR p_total<>5 OR p_started_at IS NULL OR p_started_at>now()+interval '1 minute' THEN RAISE EXCEPTION 'Invalid task round'; END IF;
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

CREATE OR REPLACE FUNCTION public.set_task_boosts(p_child_id uuid, p_subjects text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid; v_subjects text[];
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 v_subjects := ARRAY(SELECT DISTINCT s FROM unnest(COALESCE(p_subjects, '{}'::text[])) s ORDER BY s);
 IF NOT (v_subjects <@ ARRAY['matte', 'svenska', 'engelska', 'fragesport']::text[]) THEN RAISE EXCEPTION 'Invalid subjects'; END IF;
 INSERT INTO public.daily_screen_time_settings (child_id, boosted_subjects, updated_by, updated_at) VALUES (p_child_id, v_subjects, v_parent, now())
 ON CONFLICT (child_id) DO UPDATE SET boosted_subjects = EXCLUDED.boosted_subjects, updated_by = EXCLUDED.updated_by, updated_at = now();
 RETURN jsonb_build_object('boosted_subjects', to_jsonb(v_subjects));
END $$;
REVOKE ALL ON FUNCTION public.set_task_boosts(uuid, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_task_boosts(uuid, text[]) TO authenticated;

-- 2) Minnesträning: ett försök per rad. Appen sparar efter varje klarad sekvens med hur många i rad försöket har nått.
CREATE TABLE IF NOT EXISTS public.memory_rounds (
  id uuid PRIMARY KEY,
  profile_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  exercise text NOT NULL CHECK (exercise IN ('farger','siffror','monster','ord','positioner','ljud','objekt','riktningar','kombinationer','saknas')),
  day date NOT NULL,
  started_at timestamptz NOT NULL,
  sequences integer NOT NULL DEFAULT 0 CHECK (sequences BETWEEN 0 AND 100),
  earned_minutes integer NOT NULL DEFAULT 0 CHECK (earned_minutes >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS memory_rounds_profile_day ON public.memory_rounds (profile_id, day);
GRANT SELECT ON public.memory_rounds TO authenticated;
GRANT ALL ON public.memory_rounds TO service_role;
ALTER TABLE public.memory_rounds ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Read own memory rounds" ON public.memory_rounds;
CREATE POLICY "Read own memory rounds" ON public.memory_rounds FOR SELECT TO authenticated USING (public.owns_profile(profile_id));
DROP POLICY IF EXISTS "Parents read linked memory rounds" ON public.memory_rounds;
CREATE POLICY "Parents read linked memory rounds" ON public.memory_rounds FOR SELECT TO authenticated USING (public.is_parent_of_profile(profile_id));

-- Minuterna för sekvenserna efter p_from till och med p_to: 1 min var, och 3 extra för var 5:e i rad.
CREATE OR REPLACE FUNCTION public.memory_minutes(p_from integer, p_to integer)
RETURNS integer LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE WHEN p_to IS NULL OR p_to <= GREATEST(COALESCE(p_from, 0), 0) THEN 0
  ELSE (p_to - GREATEST(COALESCE(p_from, 0), 0)) + 3 * (p_to / 5 - GREATEST(COALESCE(p_from, 0), 0) / 5) END
$$;

-- Sparar hur långt ett försök har kommit. Bara sekvenser över dagens rekord (från barnets andra försök samma dag) ger minuter.
-- Samma försök kan sparas igen: siffran växer bara, och minuterna ges aldrig två gånger.
CREATE OR REPLACE FUNCTION public.save_memory_round(p_id uuid, p_exercise text, p_sequences integer, p_started_at timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_row public.memory_rounds%ROWTYPE; v_found boolean; v_day date; v_other integer; v_added integer := 0; v_today integer; v_record integer; v_balance integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL OR p_id IS NULL OR p_exercise IS NULL
  OR p_exercise NOT IN ('farger','siffror','monster','ord','positioner','ljud','objekt','riktningar','kombinationer','saknas')
  OR p_sequences IS NULL OR p_sequences NOT BETWEEN 0 AND 100
  OR p_started_at IS NULL OR p_started_at > now() + interval '1 minute' OR p_started_at < now() - interval '12 hours'
  -- Varje sekvens tar minst två sekunder att se och svara på.
  OR p_sequences > floor(extract(epoch FROM (now() - p_started_at)) / 2)::integer + 1
 THEN RAISE EXCEPTION 'Invalid memory round'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_profile::text,0));
 SELECT * INTO v_row FROM public.memory_rounds WHERE id=p_id;
 v_found := FOUND;
 IF v_found AND (v_row.profile_id<>v_profile OR v_row.exercise<>p_exercise OR v_row.started_at<>p_started_at) THEN RAISE EXCEPTION 'Memory round mismatch'; END IF;
 v_day := CASE WHEN v_found THEN v_row.day ELSE (now() AT TIME ZONE 'Europe/Stockholm')::date END;
 SELECT COALESCE(max(sequences),0) INTO v_other FROM public.memory_rounds WHERE profile_id=v_profile AND day=v_day AND id<>p_id;
 IF NOT v_found THEN
  INSERT INTO public.memory_rounds(id,profile_id,exercise,day,started_at,sequences,earned_minutes) VALUES(p_id,v_profile,p_exercise,v_day,p_started_at,0,0) RETURNING * INTO v_row;
 END IF;
 IF p_sequences > v_row.sequences THEN
  v_added := GREATEST(0, public.memory_minutes(v_other, p_sequences) - v_row.earned_minutes);
  UPDATE public.memory_rounds SET sequences=p_sequences, earned_minutes=v_row.earned_minutes+v_added, updated_at=now() WHERE id=p_id RETURNING * INTO v_row;
  IF v_added > 0 THEN
   INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_added) ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining;
  END IF;
 END IF;
 SELECT COALESCE(sum(earned_minutes),0)::integer, COALESCE(max(sequences),0) INTO v_today, v_record FROM public.memory_rounds WHERE profile_id=v_profile AND day=v_day;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
 RETURN jsonb_build_object('sequences',v_row.sequences,'earned_minutes',v_row.earned_minutes,'added_minutes',v_added,'today_minutes',v_today,'record',v_record,'balance',COALESCE(v_balance,0));
END $$;
REVOKE ALL ON FUNCTION public.save_memory_round(uuid,text,integer,timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_memory_round(uuid,text,integer,timestamptz) TO authenticated;

-- Dagens rekord och minuter från minnesträningen, och barnets bästa försök per övning (styr var nästa försök börjar).
CREATE OR REPLACE FUNCTION public.memory_status()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date; v_record integer; v_today integer; v_best jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Not allowed'; END IF;
 SELECT COALESCE(max(sequences),0), COALESCE(sum(earned_minutes),0)::integer INTO v_record, v_today FROM public.memory_rounds WHERE profile_id=v_profile AND day=v_day;
 SELECT COALESCE(jsonb_object_agg(exercise, best), '{}'::jsonb) INTO v_best FROM (SELECT exercise, max(sequences) AS best FROM public.memory_rounds WHERE profile_id=v_profile GROUP BY exercise) b;
 RETURN jsonb_build_object('day',v_day,'record',v_record,'today_minutes',v_today,'best',v_best);
END $$;
REVOKE ALL ON FUNCTION public.memory_status() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.memory_status() TO authenticated;

NOTIFY pgrst,'reload schema';