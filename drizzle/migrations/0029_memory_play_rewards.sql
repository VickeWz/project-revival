-- Minnesträning: nya belöningar. Dagens 3 första försök ger 1 min per rätt sekvens. Därefter ger ett
-- försök bara tid för sekvenser över dagens rekord (det bästa av dagens tidigare försök), 3 min per sekvens.
 
-- 1. Vilket försök i ordningen det är i dag (1, 2, 3, …). Sätts av databasen när försöket sparas första gången.
ALTER TABLE public.memory_rounds ADD COLUMN IF NOT EXISTS play_number integer CHECK (play_number IS NULL OR play_number >= 1);
UPDATE public.memory_rounds m SET play_number = n.rn
FROM (SELECT id, row_number() OVER (PARTITION BY profile_id, day ORDER BY started_at, id)::integer AS rn FROM public.memory_rounds) n
WHERE m.id = n.id AND m.play_number IS NULL;
 
-- 2. Minuterna för ett helt försök: försök 1–3 ger 1 min per sekvens, senare försök 3 min per sekvens över rekordet.
CREATE OR REPLACE FUNCTION public.memory_play_minutes(p_play_number integer, p_record integer, p_sequences integer)
RETURNS integer LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE
  WHEN p_sequences IS NULL OR p_sequences <= 0 THEN 0
  WHEN COALESCE(p_play_number, 1) <= 3 THEN p_sequences
  ELSE 3 * GREATEST(0, p_sequences - GREATEST(COALESCE(p_record, 0), 0))
 END
$$;
 
-- 3. Sparar hur långt ett försök har kommit (appen sparar när försöket startar och efter varje rätt sekvens).
--    Samma försök kan sparas igen: siffran växer bara, och minuterna ges aldrig två gånger.
CREATE OR REPLACE FUNCTION public.save_memory_round(p_id uuid, p_exercise text, p_sequences integer, p_started_at timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_row public.memory_rounds%ROWTYPE; v_found boolean; v_day date; v_number integer; v_record_before integer;
 v_added integer := 0; v_today integer; v_record integer; v_plays integer; v_balance integer;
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
 IF v_found THEN
  v_day := v_row.day;
  v_number := COALESCE(v_row.play_number, 1);
 ELSE
  v_day := (now() AT TIME ZONE 'Europe/Stockholm')::date;
  SELECT count(*)::integer + 1 INTO v_number FROM public.memory_rounds WHERE profile_id=v_profile AND day=v_day;
  INSERT INTO public.memory_rounds(id,profile_id,exercise,day,started_at,sequences,earned_minutes,play_number)
   VALUES(p_id,v_profile,p_exercise,v_day,p_started_at,0,0,v_number) RETURNING * INTO v_row;
 END IF;
 -- Rekordet före det här försöket: flest i rad i dagens tidigare försök.
 SELECT COALESCE(max(sequences),0) INTO v_record_before FROM public.memory_rounds
  WHERE profile_id=v_profile AND day=v_day AND id<>p_id AND COALESCE(play_number, 0) < v_number;
 IF p_sequences > v_row.sequences THEN
  v_added := GREATEST(0, public.memory_play_minutes(v_number, v_record_before, p_sequences) - v_row.earned_minutes);
  UPDATE public.memory_rounds SET sequences=p_sequences, earned_minutes=v_row.earned_minutes+v_added, updated_at=now() WHERE id=p_id RETURNING * INTO v_row;
  IF v_added > 0 THEN
   INSERT INTO public.screen_time_balance(user_id,minutes_remaining) VALUES(v_profile,v_added)
   ON CONFLICT(user_id) DO UPDATE SET minutes_remaining=screen_time_balance.minutes_remaining+EXCLUDED.minutes_remaining;
  END IF;
 END IF;
 SELECT COALESCE(sum(earned_minutes),0)::integer, COALESCE(max(sequences),0), count(*)::integer INTO v_today, v_record, v_plays
  FROM public.memory_rounds WHERE profile_id=v_profile AND day=v_day;
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile;
 RETURN jsonb_build_object('sequences',v_row.sequences,'earned_minutes',v_row.earned_minutes,'added_minutes',v_added,'today_minutes',v_today,
  'record',v_record,'record_before',v_record_before,'play_number',v_number,'plays',v_plays,'balance',COALESCE(v_balance,0));
END $$;
REVOKE ALL ON FUNCTION public.save_memory_round(uuid,text,integer,timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_memory_round(uuid,text,integer,timestamptz) TO authenticated;
 
-- 4. Dagens rekord, minuter och antal försök, och barnets bästa försök per övning.
CREATE OR REPLACE FUNCTION public.memory_status()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=public AS $$
DECLARE v_profile uuid; v_day date := (now() AT TIME ZONE 'Europe/Stockholm')::date; v_record integer; v_today integer; v_plays integer; v_best jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_profile FROM public.profiles WHERE user_id=auth.uid();
 IF v_profile IS NULL THEN RAISE EXCEPTION 'Not allowed'; END IF;
 SELECT COALESCE(max(sequences),0), COALESCE(sum(earned_minutes),0)::integer, count(*)::integer INTO v_record, v_today, v_plays
  FROM public.memory_rounds WHERE profile_id=v_profile AND day=v_day;
 SELECT COALESCE(jsonb_object_agg(exercise, best), '{}'::jsonb) INTO v_best FROM (SELECT exercise, max(sequences) AS best FROM public.memory_rounds WHERE profile_id=v_profile GROUP BY exercise) b;
 RETURN jsonb_build_object('day',v_day,'record',v_record,'today_minutes',v_today,'plays',v_plays,'best',v_best);
END $$;
REVOKE ALL ON FUNCTION public.memory_status() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.memory_status() TO authenticated;
 
-- 5. Den gamla belöningen (1 min per sekvens och 3 extra var femte, bara över rekordet) används inte längre.
DROP FUNCTION IF EXISTS public.memory_minutes(integer, integer);
 
NOTIFY pgrst,'reload schema';