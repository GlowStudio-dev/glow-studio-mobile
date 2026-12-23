# Glow Studio Mobile

Glow Studio for iPhone, iPad (SwiftUI) og etter hvert Android (Kotlin).
Laget av Hildrehyn. Ikke et produkt fra Signify. Philips Hue er et varemerke som tilhører Signify.

**© 2026 Hildrehyn. Med enerett. Glow Studio™ er et varemerke som tilhører Hildrehyn.**
Koden er offentlig bare for å kunne leses og bygges – den er ikke åpen kildekode. Se [LICENSE](LICENSE).

## iOS
- `ios/project.yml` – prosjektet (XcodeGen lager `GlowStudio.xcodeproj` av den)
- `ios/GlowStudio/` – kildekoden
  - `Hue/` – Hue Bridge (CLIP v2), funn med Bonjour, sertifikatfesting, nøkkelring
  - `Scan/` – 3D-scanning med RoomPlan (LiDAR) og AR-oppmåling av hjørner (uten LiDAR)
  - `Model/` – planløsningen, samme format som «Min bolig» i PC-appen
  - `Sync/` – Glow Sync: kryptert overføring til PC-en over hjemmenettet (AES-256-GCM)
  - `Views/` – skjermene
- Bygges automatisk på GitHub (Actions → «iOS – bygg og sjekk») for å sjekke at koden kompilerer.
  Installasjon på iPhone krever Apple Developer Program og TestFlight (kommer senere).

## Glow Sync (protokoll v1)
Se `glowsync.py` i PC-appen. Kort: QR-koden på PC-en inneholder adresse, port og en 256-bits nøkkel.
Alle meldinger er `POST /v1/<kommando>` med AES-256-GCM-kryptert JSON. Ingenting går via internett.
