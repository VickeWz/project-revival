# Testa GameRuns skärmtid på iPhone

## Vad koden gör och inte gör

- Hälsa ger passets slutliga steg; varje komplett 200 steg sparar 1 minut.
- Barnet väljer 1–180 minuter från sitt sparade saldo. Tiden dras en gång och ett fast tidsfönster börjar direkt, även om barnet inte använder apparna.
- Två låslägen, valda under **Ändra appar och lås** på Hem:
  - **Hela telefonen** (standard): allt spärras med Apples Managed Settings (`.all(except:)`) utom **alltid tillåtna** appar och webbplatser. GameRun måste vara bland dem, annars kan barnet inte tjäna tid. Kategorier kan inte vara undantag, bara enskilda appar och webbplatser. Låset slås inte på förrän minst en app är vald som tillåten; tills dess gäller läget Valda appar.
  - **Valda appar**: bara de valda apparna, kategorierna och webbplatserna spärras. Välj inte GameRun eller en kategori som omfattar GameRun.
- Spärrarna öppnas under tidsfönstret och spärras igen av ett Device Activity Monitor-tillägg, även när GameRun är stängd.
- **Skärmfri tid**: föräldern väljer tider och dagar på barnets sida. Under skärmfri tid är hela telefonen låst utom alltid tillåtna appar, och intjänad tid kan inte användas. En upplåsning får inte heller sträcka sig in i skärmfri tid. Monitor-tillägget låser vid starttiden även när GameRun är stängd. Schemat når telefonen när GameRun öppnas.
- **Appgränser**: föräldern skapar en gräns med namn och minuter per dag. Apparna för gränsen väljs på barnets telefon under **Ändra appar och lås** (med föräldrakod). När tiden är slut spärras de resten av dagen, även under upplåsning. Ändrade gränser eller appval gör att dagens användning räknas från noll.
- Hemskärmen, nödsamtal och vissa systemfunktioner går aldrig att spärra. Vilka inbyggda appar som spärras under Hela telefonen måste testas.
- Låsläge och appval ändras bara efter en sexsiffrig **föräldrakod**. Föräldern visar den i GameRun under barnets sida → **Låsta och tillåtna appar** → **Visa kod**. Koden gäller i 5 minuter och kan användas en gång. Efter en giltig kod är ändringar öppna i 10 minuter eller tills panelen stängs. Fem fel spärrar barnkontot i 15 minuter. Spärren finns i GameRun; Apples appväljare i sig kräver ingen kod.
- Ingen påhittad blockering visas på webben. Koden är tillagd, men Swift-kompilering, rättigheter och faktisk blockering är **inte verifierade på iPhone** här.
- De befintliga skärmarna är fortfarande Capacitor-skärmar; skärmtidsdelen är Swift. Detta gör inte hela gränssnittet till en ren SwiftUI-app.

## 1. Förbered Mac och telefon

Du behöver aktuell Xcode, Apple Developer-team med rätt signering, en fysisk iPhone med iOS 16 eller senare (eller högre version som Capacitor kräver) och aktiverat utvecklarläge på telefonen.

Använd först en separat testtelefon. För barnauktorisering ska telefonen vara inloggad med ett riktigt Apple-barnkonto i förälderns Familjedelning. Ett barnkonto i **GameRun** skapar inte ett Apple-barnkonto. Föräldern måste godkänna Apples dialog på barnets telefon.

Hämta den senaste projektkoden på din Mac och kör i projektmappen:

```sh
npm install
# Bara om ios-mappen saknas:
npx cap add ios
npm run ios
npx cap open ios
```

`npm run ios` bygger de lokala skärmarna, synkar båda Swift-pluginerna och lägger till hälsa-/rörelsetexterna. Det skapar inte ett signerat skärmtidstillägg automatiskt.

## 2. Appens rättigheter i Xcode

Välj **App**-target → **Signing & Capabilities**:

1. Välj ert Apple Developer-team och en unik Bundle Identifier (nu `com.axel.gamerun`).
2. Lägg till **HealthKit**, **Family Controls** och **App Groups**.
3. Registrera och markera **`group.com.axel.gamerun`** i App Groups. Om gruppnamnet redan ägs av någon annan, byt till ert eget i `ScreenTimeState.swift` och båda targets rättigheter.
4. Kontrollera `NSMotionUsageDescription` och `NSHealthShareUsageDescription` under Info. Behåll eventuella ytterligare HealthKit-nycklar som er HealthKit-plugin kräver.

En ren Capability-inställning räcker inte: signeringsprofilen måste innehålla samma rättigheter.

**Om appen visar "App Groups saknas i signeringen":** den installerade appen saknar App Group-rättigheten. Gör så här:
1. **App**-target → **Signing & Capabilities**: finns **App Groups** med en bock vid `group.com.axel.gamerun`? Lägg annars till den med **+ Capability**.
2. Är gruppen röd eller går inte att registrera, ägs namnet av ett annat Apple-team. Välj ett eget namn, till exempel `group.` + er Bundle Identifier, och ändra samma namn i `ScreenTimeState.swift` (`group`) och på **GameRunMonitor**-targeten.
3. Använd **Automatically manage signing** så att profilen uppdateras. Annars: skapa om provisioning-profilen på developer.apple.com med App Groups och Family Controls.
4. Kontrollera att `App.entitlements` innehåller `com.apple.security.application-groups` med gruppen, och att **Code Signing Entitlements** i Build Settings pekar på den filen.
5. **Product → Clean Build Folder**, ta bort appen från telefonen och kör igen.

Nästa kontroll är monitor-tillägget. Saknas det visar appen "Skärmtidstillägget är inte installerat" (steg 3).

## 3. Lägg till tillägget som återblockerar

1. **File → New → Target → Device Activity Monitor Extension**. Namnge det **GameRunMonitor**. Använd samma team och minst iOS 16.
2. Lägg till **Family Controls** och **App Groups** på **GameRunMonitor**, och markera samma `group.com.axel.gamerun`.
3. Ta bort den genererade monitor-klassen från targeten så ni inte har två monitorer.
4. Lägg till dessa två befintliga filer via **Add Files to…**, utan att göra nya kopior:
   - `plugins/gamerun-screen-time/ios/Monitor/GameRunActivityMonitor.swift`
   - `plugins/gamerun-screen-time/ios/Sources/GameRunScreenTimePlugin/ScreenTimeState.swift`
   Markera **bara GameRunMonitor** som target membership för dessa referenser. Pluginpaketet kompilerar redan state-filen för appen.
5. I monitor-targetens Info: behåll Xcodes vanliga bundle-nycklar och kontrollera:
   - `NSExtension → NSExtensionPointIdentifier`: `com.apple.deviceactivity.monitor-extension`
   - `NSExtension → NSExtensionPrincipalClass`: `$(PRODUCT_MODULE_NAME).GameRunActivityMonitor`
   - Ny Boolean **`GameRunMonitor` = YES**.
   `ios/Monitor/Info.plist` i pluginmappen är en referens för dessa nycklar, inte en ersättning för alla Xcodes bundle-inställningar.
6. På **App**-targetens Info, lägg till Boolean **`GameRunMonitorConfigured` = YES** efter att tillägget har konfigurerats.
7. Kontrollera att **App → Build Phases → Embed App Extensions** innehåller `GameRunMonitor.appex`. Xcode skapar detta när ni lägger till targeten; lägg till det om det saknas.
8. Välj iPhone och kör **Product → Build**, därefter **Run**.

Pluginen vägrar aktivering om App Group eller det inbäddade monitor-tillägget saknas. Markera inte konfigurationen som klar utan rätt signering.

**Om appen säger "Skärmtidstillägget är inte installerat":** texten efter kolonet säger vad som saknas. Appen kontrollerar tre saker:
1. `GameRunMonitorConfigured` = YES i appens Info (target App → Info). Xcode föreslår typen String; välj Boolean.
2. `GameRunMonitor.appex` under App → Build Phases → Embed Foundation Extensions (Destination: PlugIns, Code Sign On Copy ibockad).
3. `GameRunMonitor` = YES i tilläggets Info (target GameRunMonitor → Info).
Bygg sedan om med Clean Build Folder och ta bort appen från telefonen innan du kör igen.

## 3b. Spärrskärmen i GameRuns stil (valfritt men rekommenderat)

När barnet öppnar en låst app visar iOS en egen spärrskärm. Utan tillägg är den grå med texten "Begränsad". Med tillägget **GameRunShield** blir den vit och mörkblå med GameRuns logga:
- rubriken säger vilken app som är låst ("TikTok är låst"),
- texten säger hur barnet låser upp ("Lås upp med din skärmtid i GameRun …"),
- knappen heter **Stäng**.

Apple bestämmer layouten. GameRun väljer bara färger, logga och text.

1. **File → New → Target → Shield Configuration Extension**. Namnge det **GameRunShield**. Använd samma team och minst iOS 16.
2. Ta bort Swift-filen Xcode skapade i mappen GameRunShield (**Move to Trash**).
3. Lägg till `plugins/gamerun-screen-time/ios/Shield/GameRunShieldConfiguration.swift` via **Add Files to…**, utan att göra en ny kopia. Markera bara **GameRunShield** som target membership.
4. I tilläggets Info ska `NSExtension → NSExtensionPrincipalClass` vara `$(PRODUCT_MODULE_NAME).GameRunShieldConfiguration`. `ios/Shield/Info.plist` i pluginmappen visar nycklarna.
5. Kontrollera att **App → Build Phases → Embed Foundation Extensions** innehåller `GameRunShield.appex`.
6. Kör appen, lås upp och vänta tills tiden går ut, eller öppna en låst app. Spärrskärmen ska vara vit med GameRuns logga.

## 4. Genomför första testet

1. Logga in som barn i GameRun. Startsidan visar **Min skärmtid**.
2. Tryck **Godkänn med förälder**, slutför Apples familjegodkännande.
3. Tryck **Välj alltid tillåtna appar med förälder**. Föräldern öppnar barnets sida i sin GameRun, trycker **Visa kod** och barnet skriver in koden. Tryck **Alltid tillåtna appar**, välj **GameRun** och Telefon och spara.
   - Kontrollera också: fel kod ger "N försök kvar", samma kod två gånger nekas, och efter fem fel spärras inmatningen i 15 minuter.
4. Öppna några andra appar och Safari. De ska visa Apples blockeringsskärm. GameRun och Telefon ska gå att öppna.
   - Kontrollera särskilt om GameRun spärras om den **inte** är vald som tillåten. Spärras den inte kan varningen om GameRun i appen tas bort.
   - Anteckna vilka inbyggda appar (Meddelanden, Kamera, Inställningar, Kartor) som spärras.
   - Testa även läget **Valda appar** under **Ändra appar och lås**: välj en oviktig testapp under Appar som spärras. Bara den ska vara spärrad. Byt tillbaka till Hela telefonen.
5. Tillåt rörelse och Hälsa. Starta ett pass, gå minst 200 steg och avsluta passet. Vänta vid behov tills Hälsa hunnit uppdateras innan du avslutar.
6. Kontrollera att sparat saldo ökar med `heltal(steg / 200)` minuter. Steg som redan fanns före passet ska inte belönas igen.
7. Välj **1 minut**, tryck **Lås upp 1 min** och kontrollera att de spärrade apparna går att öppna. Saldo ska minska med exakt en minut.
8. Stäng GameRun helt medan en annan app är öppen. När minutens tidsfönster gått ut ska allt utom alltid tillåtna appar spärras igen **utan att GameRun öppnas**.
9. Öppna GameRun igen: tidsfönstret är avslutat och saldot förblir korrekt.
10. **Skärmfri tid**: ställ in skärmfri tid som börjar om 20 minuter och slutar 15 minuter senare (minsta längd är 15 minuter). Öppna GameRun på barnets telefon så att schemat synkas.
    - Försök låsa upp 30 minuter: det ska inte gå, högsta valet är minuterna fram till starten.
    - Stäng GameRun och vänta. Vid starttiden ska allt utom alltid tillåtna appar spärras, och Hem ska visa "Skärmfri tid" med sluttiden.
    - Efter sluttiden ska telefonen vara vanligt låst och gå att låsa upp igen.
    - Testa ett schema över midnatt (till exempel 23:30–00:30) och efter omstart av telefonen.
11. **Appgränser**: skapa en gräns på 1 minut. Välj en testapp för gränsen på barnets telefon (Ändra appar och lås → Appgränser). Lås upp 15 minuter och använd testappen i drygt en minut. Den ska spärras trots upplåsningen, medan andra appar fungerar. Nästa dag ska den gå att använda igen.

**Viktigt om korta tider:** Apple kräver ett monitorintervall på minst 15 minuter. Koden börjar själva monitorintervallet 16 minuter bakåt men behåller tidsfönstrets riktiga sluttid. Det är en implementeringslösning som måste verifieras på era iOS-versioner, särskilt nära midnatt; om iOS avvisar schemat lyfts inte blockeringen. Godkänd schemaläggning är inte en garanti för sekundexakt återblockering. Om 1-minutstestet inte fungerar, gå inte vidare till användare; samla Xcode-loggar och jämför ett 15-minuterstest.

## 5. Kontroller innan ni släpper appen

- Noll saldo: det ska inte gå att aktivera tid.
- Fler minuter än saldo: nekas, inget negativt saldo.
- Dubbeltryck och avbruten anslutning: samma aktiverings-ID ska inte debitera två gånger.
- Om tiden debiterades men native-aktiveringen misslyckades: **Försök igen** använder samma ID/sluttid. Ingen automatisk återbetalning görs, eftersom det inte går att bevisa att upplåsning aldrig skedde. Tidsfönstret löper från reservationen; tid kan gå förlorad vid tekniska fel.
- En aktiv session tillhör en iPhone. Ett andra tidsfönster får inte överlappa på samma barnkonto.
- Testa 1, 5 och 15 minuter; över midnatt; omstart av telefonen; bakgrund; stängd app; ändrad klocka/tidszon; återkallad rättighet. Exakt callback-tid styrs av iOS. Behandla manipulerad enhetsklocka och förfalskade steg som separata säkerhetstester, inte som något som denna kod har löst.
- Testa att barnet inte kan ändra appval utan Apples föräldragodkännande, ta bort GameRun eller kringgå blockeringen. En länkad GameRun-förälder ger inte i sig fjärrstyrning av Apples appväljare.
- Testa förälderns minutgåvor och godkända förfrågningar samtidigt med pass/aktivering. Alla saldomutationer ska vara transaktioner.
- Kontrollera att Telefon/nödvändiga tjänster och GameRun förblir tillgängliga.

## 6. TestFlight / App Store

Utveckling på egen telefon och distribution är olika steg. Begär Apples **Family Controls distribution entitlement** för appen och tillägget via Apple Developer. Konfigurera provisioning för respektive Bundle ID och App Group. Apple måste godkänna tillståndet innan TestFlight/App Store kan fungera; Lovable kan inte bevilja det.

Apples dokumentation: [Family Controls](https://developer.apple.com/documentation/familycontrols), [Configuring Family Controls](https://developer.apple.com/documentation/xcode/configuring-family-controls), [Device Activity](https://developer.apple.com/documentation/deviceactivity).