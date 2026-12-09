-- Grundtid tas bort: barnen får ingen gratis skärmtid när dagen börjar. All skärmtid tjänas med rörelse
-- och uppgifter, eller ges av en förälder. Grundtid som redan getts i dag får barnet behålla; det som inte
-- används försvinner vid midnatt som förut.
-- 1. Alla barn får 0 i grundtid.
UPDATE public.daily_screen_time_settings SET minutes = 0, updated_at = now() WHERE minutes <> 0;
-- 2. Grundtid går inte att välja längre (set_daily_screen_time med mer än 0 nekas).
ALTER TABLE public.daily_screen_time_settings DROP CONSTRAINT IF EXISTS daily_screen_time_settings_no_base;
ALTER TABLE public.daily_screen_time_settings ADD CONSTRAINT daily_screen_time_settings_no_base CHECK (minutes = 0);
NOTIFY pgrst,'reload schema';