# Sestante

[![CI](https://github.com/AGESCI-Campania/sestante/actions/workflows/ci.yml/badge.svg)](https://github.com/AGESCI-Campania/sestante/actions/workflows/ci.yml)
![License](https://img.shields.io/badge/license-MIT-blue.svg)
![Powered by Authentik](https://img.shields.io/badge/powered%20by-Authentik-fb5607.svg)
![Docker Compose](https://img.shields.io/badge/deploy-Docker%20Compose-2496ED.svg)
![Status](https://img.shields.io/badge/status-in%20produzione-brightgreen.svg)
[![Linee guida](https://img.shields.io/badge/linee%20guida-v2.6-6F2C91.svg)](https://github.com/AGESCI-Campania/agesci-campania-linee-guida)

Identity Provider SSO condiviso per le piattaforme AGESCI Campania (Plancia, Tana
e future). Basato su [Authentik](https://goauthentik.io) (open source, MIT).

Questo repository contiene la configurazione di deployment (Docker Compose, variabili
d'ambiente, Blueprints) — non è un'applicazione Django custom.

## Documentazione

- `Sestante_Progettazione.md` — documento di progettazione completo (architettura, modello
  dei ruoli, roadmap, decisioni prese)
- `CLAUDE.md` — riferimento operativo per la continuità con Claude Code
- [`docs/INTEGRAZIONE-SSO.md`](docs/INTEGRAZIONE-SSO.md) — **come collegare una piattaforma a
  Sestante** (da dare agli agenti degli altri repo:
  <https://raw.githubusercontent.com/AGESCI-Campania/sestante/main/docs/INTEGRAZIONE-SSO.md>)
- [`docs/installazione.md`](docs/installazione.md) — installazione, configurazione iniziale e aggiornamento sul server
- [`docs/BACKUP.md`](docs/BACKUP.md) — backup notturno, copia cifrata su Google Drive, ripristino
- [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) — cosa può fare la segreteria regionale (gruppo `gestione-utenti`)
- [`docs/INVITI-PIATTAFORME.md`](docs/INVITI-PIATTAFORME.md) — inviti creati dalle piattaforme, account validi per la sola piattaforma che invita
- [`docs/MFA-GOOGLE-APPLE.md`](docs/MFA-GOOGLE-APPLE.md) — **accesso con Google e Apple e MFA**: attivazione sui portali e sul server, istruzioni per gli utenti
- [`docs/AIUTO-ACCESSO.md`](docs/AIUTO-ACCESSO.md) — **guida per gli utenti** che non riescono ad accedere (password dimenticata, telefono perso), con screenshot

## Installazione e aggiornamento

Prerequisito: [agesci-campania-web-frontend](https://github.com/AGESCI-Campania/agesci-campania-web-frontend)
installato sul server (reverse proxy Caddy e rete `agesci-proxy`).

```bash
git clone https://github.com/AGESCI-Campania/sestante.git /opt/sestante
/opt/sestante/scripts/installa.sh    # prima installazione
/opt/sestante/scripts/aggiorna.sh    # aggiornamenti successivi
```

## Stato

In produzione sul server dedicato, `https://auth.agescicampania.net`. Stato delle fasi in
`CLAUDE.md`, lavori aperti in `TODO.md`.

## Piattaforme collegate

| Piattaforma | Stato |
|---|---|
| Plancia | Collegata |
| Tana | Collegata (in produzione, per ora in modalità demo) |
| Timone | Collegata |

## Licenza

MIT © Andrea Bruno
