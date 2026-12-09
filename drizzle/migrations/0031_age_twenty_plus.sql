-- Ålder 20+: barnet kan välja "20+" när kontot skapas och föräldern kan välja det under Ålder. Det sparas som
-- födelseåret för 20 år i år. Rörelseformeln för alla från 18 år och uppåt är densamma som för 18 år.

-- 1. När kontot skapas: åldern 5–20 år i år sparas (förut 5–19). Annat ignoreras; kontot skapas ändå.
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
    -- Barnets ålder från registreringen, som födelseår (5–20 år i år, där 20 betyder 20+). Annat ignoreras; kontot skapas ändå.
    IF _birth ~ '^[0-9]{4}$' THEN
      IF _birth::integer BETWEEN _year - 20 AND _year - 5 THEN
        INSERT INTO public.daily_screen_time_settings (child_id, birth_year) VALUES (_pid, _birth::integer)
        ON CONFLICT (child_id) DO UPDATE SET birth_year = EXCLUDED.birth_year;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- 2. När föräldern sparar: födelseår från 1990 till för 3 år sedan (förut högst 25 år), så att ett barn som
--    var 20+ kan få sina andra inställningar ändrade även när det har blivit äldre än 25.
CREATE OR REPLACE FUNCTION public.set_movement_formula(p_child_id uuid, p_birth_year integer, p_steps_per_minute integer, p_minutes_per_km integer, p_daily_steps_max_minutes integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_parent uuid; v_year integer := extract(year FROM now() AT TIME ZONE 'Europe/Stockholm')::integer; v_s public.daily_screen_time_settings%ROWTYPE;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sign in required'; END IF;
 SELECT id INTO v_parent FROM public.profiles WHERE user_id=auth.uid() AND role='parent';
 IF v_parent IS NULL OR p_child_id IS NULL OR NOT public.is_parent_of_profile(p_child_id) THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF (p_birth_year IS NOT NULL AND p_birth_year NOT BETWEEN 1990 AND v_year-3)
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

NOTIFY pgrst,'reload schema';