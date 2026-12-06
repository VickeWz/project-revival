-- Fler utmaningar under Rörelse: nio nya med de typer som redan finns, och en ny ordning med dagens först. Bara data, inga funktioner ändras.
INSERT INTO public.movement_challenges(id,title,description,period,kind,target,min_meters,reward_minutes,sort) VALUES
 ('dag-1km','Dagens kilometer','Rör dig 1 km i pass i dag.','day','distance',1000,0,5,10),
 ('dag-2km','Två kilometer i dag','Rör dig 2 km i pass i dag.','day','distance',2000,0,10,11),
 ('dag-3km','Tre kilometer i dag','Klarar du 3 km i pass i dag?','day','distance',3000,0,15,12),
 ('dag-2pass','Två pass i dag','Gör två pass på minst 500 m var i dag.','day','passes',2,500,8,13),
 ('vecka-5km','5 km på en vecka','Gå, jogga eller spring 5 km i pass den här veckan.','week','distance',5000,0,20,20),
 ('vecka-10km','10 km på en vecka','Klarar du dubbla? 10 km i pass den här veckanartifacts.','week','distance',10000,0,30,21),
 ('vecka-20km','20 km på en vecka','För den som vill mest: 20 km i pass den här veckan.','week','distance',20000,0,45,22),
 ('vecka-3pass','Tre pass','Gör tre pass på minst 1 km var den här veckan.','week','passes',3,1000,15,30),
 ('vecka-5pass','Fem pass','Gör fem pass på minst 1 km var den här veckan.','week','passes',5,1000,25,31),
 ('tre-dagar','Tre dagar i rad','Rör dig minst 1 km i pass tre dagar i rad.','week','streak',3,1000,15,40),
 ('fem-dagar','Fem dagar i rad','Rör dig minst 1 km i pass fem dagar i rad.','week','streak',5,1000,30,41),
 ('alla-dagar','Hela veckan','Rör dig minst 500 m i pass varje dag, måndag till söndag.','week','streak',7,500,45,42),
 ('langpass-3km','Långpass 3 km','Rör dig 3 km i ett och samma pass.','week','long_pass',3000,0,15,50),
 ('langpass-5km','Långpass 5 km','Rör dig 5 km i ett och samma pass.','week','long_pass',5000,0,25,51),
 ('langpass-10km','En mil','Rör dig 10 km, en hel mil, i ett och samma pass.','week','long_pass',10000,0,45,52)
ON CONFLICT (id) DO UPDATE SET
 title=EXCLUDED.title, description=EXCLUDED.description, period=EXCLUDED.period, kind=EXCLUDED.kind, target=EXCLUDED.target,
 min_meters=EXCLUDED.min_meters, reward_minutes=EXCLUDED.reward_minutes, sort=EXCLUDED.sort;

NOTIFY pgrst,'reload schema';