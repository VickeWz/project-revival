-- Mer skärmtid för rörelse: passkurvan × 2 och 60 minuter per dag för steg utanför pass om föräldern inte har valt något annat (var 30). Samma som 0021 i övrigt. Bara internt.
CREATE OR REPLACE FUNCTION public.movement_pass_minutes(p_steps integer, p_meters integer, p_steps_per_minute integer, p_minutes_per_km integer)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path=public AS $$
DECLARE v_points double precision;
BEGIN
 IF COALESCE(p_steps_per_minute,0) <= 0 THEN RETURN 0; END IF;
 v_points := (greatest(COALESCE(p_steps,0),0)::double precision*1000
   + greatest(COALESCE(p_meters,0),0)::double precision*greatest(COALESCE(p_minutes_per_km,0),0)*p_steps_per_minute)
  / (p_steps_per_minute::double precision*1000);
 IF v_points <= 0 THEN RETURN 0; END IF;
 IF v_points <= 80 THEN RETURN floor(80*(power(2::double precision, v_points/40)-1) + 1e-9::double precision)::integer; END IF;
 RETURN floor(240 + 8*ln(2::double precision)*(v_points-80) + 1e-9::double precision)::integer;
END $$;
REVOKE ALL ON FUNCTION public.movement_pass_minutes(integer,integer,integer,integer) FROM PUBLIC, anon, authenticated;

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
 daily_steps_max_minutes := COALESCE(v_s.daily_steps_max_minutes, 60);
END $$;
REVOKE ALL ON FUNCTION public.movement_formula(uuid) FROM PUBLIC, anon, authenticated;

NOTIFY pgrst,'reload schema';