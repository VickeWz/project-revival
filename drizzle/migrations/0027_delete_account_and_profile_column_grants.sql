-- 1. Profiler: användaren får bara ändra sitt namn, sin bild och att introduktionen är klar.
--    Förut kunde ett barn ändra sin egen roll till förälder.
REVOKE UPDATE ON public.profiles FROM authenticated;
GRANT UPDATE (display_name, avatar_url, onboarding_complete) ON public.profiles TO authenticated;
 
-- 2. Raderar ett konto helt: rader som inte tas bort av sig själva först, sedan inloggningen
--    (auth.users), som tar med profilen och allt annat som hör till den.
CREATE OR REPLACE FUNCTION public.delete_account_data(p_profile uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_user uuid;
BEGIN
 SELECT user_id INTO v_user FROM public.profiles WHERE id = p_profile;
 IF v_user IS NULL THEN RETURN; END IF;
 DELETE FROM public.screen_time_grants
  WHERE child_id = p_profile OR parent_id = p_profile
     OR request_id IN (SELECT id FROM public.screen_time_requests WHERE child_id = p_profile OR parent_id = p_profile);
 DELETE FROM public.child_pairing_codes WHERE child_id = p_profile;
 DELETE FROM public.parent_pairing_attempts WHERE parent_id = p_profile;
 DELETE FROM public.current_daily_steps WHERE child_id = p_profile;
 DELETE FROM auth.users WHERE id = v_user;
END $$;
REVOKE ALL ON FUNCTION public.delete_account_data(uuid) FROM PUBLIC, anon, authenticated;
 
-- 3. Radera mitt konto. Ett barn som är kopplat till en förälder behöver förälderns kod
--    (samma kod som för låsta appar, "Visa kod" i föräldraappen). Svarar med status:
--    deleted, code_required, invalid (attemptsRemaining) eller blocked (blockedUntil).
CREATE OR REPLACE FUNCTION public.delete_my_account(p_code text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_profile public.profiles%ROWTYPE; v_check jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT * INTO v_profile FROM public.profiles WHERE user_id = auth.uid();
 IF v_profile.id IS NULL THEN
  DELETE FROM auth.users WHERE id = auth.uid();
  RETURN jsonb_build_object('status', 'deleted');
 END IF;
 IF v_profile.role = 'child' AND EXISTS (SELECT 1 FROM public.parent_child_links WHERE child_id = v_profile.id) THEN
  IF p_code IS NULL OR btrim(p_code) = '' THEN RETURN jsonb_build_object('status', 'code_required'); END IF;
  v_check := public.consume_device_change_code(btrim(p_code));
  IF v_check->>'status' IS DISTINCT FROM 'ok' THEN RETURN v_check; END IF;
 END IF;
 PERFORM public.delete_account_data(v_profile.id);
 RETURN jsonb_build_object('status', 'deleted');
END $$;
REVOKE ALL ON FUNCTION public.delete_my_account(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_account(text) TO authenticated;
 
-- 4. En förälder raderar ett kopplat barns konto.
CREATE OR REPLACE FUNCTION public.delete_child_account(p_child_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_parent uuid;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id = auth.uid() AND role = 'parent';
 IF v_parent IS NULL THEN RAISE EXCEPTION 'Parent account required'; END IF;
 IF p_child_id IS NULL OR NOT EXISTS (
   SELECT 1 FROM public.parent_child_links l JOIN public.profiles c ON c.id = l.child_id AND c.role = 'child'
   WHERE l.parent_id = v_parent AND l.child_id = p_child_id) THEN
  RAISE EXCEPTION 'Child not linked';
 END IF;
 PERFORM public.delete_account_data(p_child_id);
 RETURN jsonb_build_object('status', 'deleted');
END $$;
REVOKE ALL ON FUNCTION public.delete_child_account(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_child_account(uuid) TO authenticated;
 
NOTIFY pgrst,'reload schema';