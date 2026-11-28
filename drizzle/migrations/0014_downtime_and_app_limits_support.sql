-- 1. Barnet får läsa sina egna scheman och appgränser
CREATE POLICY "Children can view own downtime" ON public.downtime_schedules
  FOR SELECT TO authenticated USING (public.owns_profile(child_id));
CREATE POLICY "Children can view own app limits" ON public.app_limits
  FOR SELECT TO authenticated USING (public.owns_profile(child_id));

-- 2. Skärmfri tid i svensk tid, och redeem_screen_time nekar upplåsning under eller in i den
CREATE OR REPLACE FUNCTION public.child_downtime_bounds(p_child_id uuid, p_at timestamptz)
RETURNS TABLE (active_until timestamptz, next_start timestamptz)
LANGUAGE plpgsql STABLE SET search_path = public AS $$
DECLARE v_local timestamp := p_at AT TIME ZONE 'Europe/Stockholm'; r record; d integer; v_day date; v_start timestamp; v_end timestamp;
BEGIN
 active_until := NULL; next_start := NULL;
 FOR r IN SELECT start_time, end_time, days_enabled FROM public.downtime_schedules
          WHERE child_id = p_child_id AND is_enabled AND start_time <> end_time LOOP
  FOR d IN -1..7 LOOP
   v_day := v_local::date + d;
   CONTINUE WHEN NOT ((ARRAY['Sun','Mon','Tue','Wed','Thu','Fri','Sat'])[extract(dow from v_day)::integer + 1] = ANY (r.days_enabled));
   v_start := v_day + r.start_time;
   v_end := (CASE WHEN r.end_time > r.start_time THEN v_day ELSE v_day + 1 END) + r.end_time;
   IF v_start <= v_local AND v_local < v_end THEN
    active_until := GREATEST(active_until, v_end AT TIME ZONE 'Europe/Stockholm');
   END IF;
   IF v_start > v_local THEN
    next_start := LEAST(next_start, v_start AT TIME ZONE 'Europe/Stockholm');
   END IF;
  END LOOP;
 END LOOP;
 RETURN NEXT;
END $$;
REVOKE ALL ON FUNCTION public.child_downtime_bounds(uuid, timestamptz) FROM PUBLIC, anon, authenticated;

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
 SELECT minutes_remaining INTO v_balance FROM public.screen_time_balance WHERE user_id=v_profile FOR UPDATE;
 IF v_balance IS NULL OR v_balance<p_minutes THEN RAISE EXCEPTION 'Insufficient balance'; END IF;
 UPDATE public.screen_time_balance SET minutes_remaining=minutes_remaining-p_minutes,last_updated=now() WHERE user_id=v_profile RETURNING minutes_remaining INTO v_balance;
 INSERT INTO public.screen_time_sessions(id,profile_id,device_id,minutes,expires_at,balance_after) VALUES(p_id,v_profile,p_device_id,p_minutes,now()+make_interval(mins=>p_minutes),v_balance) RETURNING * INTO v_session;
 RETURN to_jsonb(v_session);
END $$;
REVOKE ALL ON FUNCTION public.redeem_screen_time(uuid,uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.redeem_screen_time(uuid,uuid,integer) TO authenticated;

-- 3. Ändringar i skärmfri tid och appgränser når barnets app direkt (realtime)
ALTER PUBLICATION supabase_realtime ADD TABLE public.downtime_schedules, public.app_limits;

-- 4. Apparna på barnets Android-telefon (bara namn och paketnamn)
CREATE TABLE public.child_apps (
  child_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  package_name text NOT NULL CHECK (char_length(package_name) <= 255 AND package_name ~ '^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$'),
  label text NOT NULL CHECK (char_length(label) BETWEEN 1 AND 100),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (child_id, package_name)
);
GRANT SELECT ON public.child_apps TO authenticated;
GRANT ALL ON public.child_apps TO service_role;
ALTER TABLE public.child_apps ENABLE ROW LEVEL SECURITY;
CREATE POLICY "Read own or linked child apps" ON public.child_apps FOR SELECT TO authenticated
  USING (public.owns_profile(child_id) OR public.is_parent_of_profile(child_id));

CREATE OR REPLACE FUNCTION public.sync_child_apps(p_apps jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_child uuid; v_count integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_child FROM public.profiles WHERE user_id = auth.uid() AND role = 'child';
 IF v_child IS NULL THEN RAISE EXCEPTION 'Child profile required'; END IF;
 IF p_apps IS NULL OR jsonb_typeof(p_apps) <> 'array' OR jsonb_array_length(p_apps) > 500 THEN RAISE EXCEPTION 'Invalid apps'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_child::text, 1));
 DELETE FROM public.child_apps c WHERE c.child_id = v_child
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_apps) a WHERE a->>'id' = c.package_name);
 INSERT INTO public.child_apps (child_id, package_name, label)
 SELECT DISTINCT ON (a->>'id') v_child, a->>'id', left(btrim(a->>'name'), 100)
 FROM jsonb_array_elements(p_apps) a
 WHERE a->>'id' ~ '^[A-Za-z0-9_]+(\.[A-Za-z0-9_]+)+$' AND char_length(a->>'id') <= 255 AND btrim(COALESCE(a->>'name', '')) <> ''
 ORDER BY a->>'id'
 ON CONFLICT (child_id, package_name) DO UPDATE SET label = EXCLUDED.label, updated_at = now();
 SELECT count(*) INTO v_count FROM public.child_apps WHERE child_id = v_child;
 RETURN v_count;
END $$;
REVOKE ALL ON FUNCTION public.sync_child_apps(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sync_child_apps(jsonb) TO authenticated;

-- 5. Appar som föräldern valt för en appgräns (tom = väljs på telefonen)
ALTER TABLE public.app_limits ADD COLUMN app_packages text[] NOT NULL DEFAULT '{}'
  CHECK (cardinality(app_packages) <= 200);