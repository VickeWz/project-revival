-- Skärmfri tid är tiden då barnets appar är låsta och låses upp med intjänad tid, så den hindrar aldrig upplåsning.
-- redeem_screen_time (0015) frågar child_downtime_bounds, som nu alltid svarar att ingen spärr gäller.
CREATE OR REPLACE FUNCTION public.child_downtime_bounds(p_child_id uuid, p_at timestamptz)
RETURNS TABLE (active_until timestamptz, next_start timestamptz)
LANGUAGE sql STABLE SET search_path = public AS $$
  SELECT NULL::timestamptz, NULL::timestamptz
$$;
REVOKE ALL ON FUNCTION public.child_downtime_bounds(uuid, timestamptz) FROM PUBLIC, anon, authenticated;