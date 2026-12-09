-- Appikoner: barnets Android-telefon delar varje apps egen ikon (en liten bild, 64 × 64) med kopplade
-- föräldrar, så att föräldraappen visar appens riktiga ikon när föräldern väljer appar för appgränser.
 
-- 1. En ikon per app i child_apps: bara en liten PNG eller WebP som data-URL, högst 16 000 tecken.
ALTER TABLE public.child_apps ADD COLUMN IF NOT EXISTS icon text;
ALTER TABLE public.child_apps DROP CONSTRAINT IF EXISTS child_apps_icon_check;
ALTER TABLE public.child_apps ADD CONSTRAINT child_apps_icon_check CHECK (
  icon IS NULL OR (char_length(icon) <= 16000 AND icon ~ '^data:image/(png|webp);base64,[A-Za-z0-9+/]+={0,2}$')
);
 
-- 2. Barnet sparar ikonerna för sina egna appar, högst 50 per anrop. Appar som inte finns i listan
--    (sync_child_apps) och ogiltiga bilder hoppas över. sync_child_apps rör inte ikonerna.
CREATE OR REPLACE FUNCTION public.set_child_app_icons(p_icons jsonb)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_child uuid; v_count integer;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_child FROM public.profiles WHERE user_id = auth.uid() AND role = 'child';
 IF v_child IS NULL THEN RAISE EXCEPTION 'Child profile required'; END IF;
 IF p_icons IS NULL OR jsonb_typeof(p_icons) <> 'array' OR jsonb_array_length(p_icons) > 50 THEN RAISE EXCEPTION 'Invalid icons'; END IF;
 UPDATE public.child_apps c SET icon = i.icon, updated_at = now()
 FROM (
   SELECT DISTINCT ON (a->>'id') a->>'id' AS id, a->>'icon' AS icon
   FROM jsonb_array_elements(p_icons) a
   WHERE jsonb_typeof(a) = 'object' AND jsonb_typeof(a->'icon') = 'string'
     AND char_length(a->>'icon') <= 16000 AND a->>'icon' ~ '^data:image/(png|webp);base64,[A-Za-z0-9+/]+={0,2}$'
   ORDER BY a->>'id'
 ) i
 WHERE c.child_id = v_child AND c.package_name = i.id AND c.icon IS DISTINCT FROM i.icon;
 GET DIAGNOSTICS v_count = ROW_COUNT;
 RETURN v_count;
END $$;
REVOKE ALL ON FUNCTION public.set_child_app_icons(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_child_app_icons(jsonb) TO authenticated;
 
NOTIFY pgrst,'reload schema';