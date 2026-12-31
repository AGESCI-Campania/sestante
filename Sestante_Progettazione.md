# Sestante — Identity Provider SSO per le piattaforme AGESCI Campania
### Documento di progettazione

> Documento di **architettura e progettazione**, non di implementazione. Le decisioni sono
> numerate al § 10.
> **Sestante** è uno strumento di navigazione, coerente col filo nautico Plancia/Bussola.
> Decisione di partenza: adottiamo **Authentik** come Identity Provider invece di costruire un
> provider OIDC custom in Django. Questo documento disegna come Authentik si inserisce
> nell'ecosistema AGESCI Campania (Plancia, Tana, Bussola, Catello, futuri), non come funziona
> Authentik internamente (per quello, la documentazione ufficiale resta la fonte primaria).

---

## 1. Obiettivo

Un utente che si autentica su una piattaforma (es. Plancia) non deve ripetere il login
passando a un'altra (es. Bussola). Ogni piattaforma mantiene comunque i propri ruoli locali
specifici (PGV/CRP/CSQ in Plancia, ruoli gruppo in Catello, ecc.). Due ruoli sono invece
**globali**, validi automaticamente su ogni piattaforma collegata all'SSO:

- **ADMIN multi-piattaforma** — amministra tutte le piattaforme
- **SEGRETERIA** — ha questo ruolo su tutte le piattaforme

A questi si affianca l'**ADMIN locale**, che resta un ruolo come gli altri gestito dalla
singola piattaforma (scoped solo a quella), non dall'IdP — coerente con la decisione presa
nella sessione precedente.

## 2. Perché Authentik (riepilogo della decisione)

- Stack Python/Django/Celery/PostgreSQL, coerente con l'ecosistema esistente
- Licenza MIT (community edition), utilizzabile liberamente
- Deployment via Docker Compose, footprint contenuto — stesso pattern operativo di
  Plancia/Catello
- Provider OIDC/OAuth2 certificato, con gestione utenti, gruppi, MFA e API di
  amministrazione già pronte — non lo costruiamo, lo configuriamo

## 3. Architettura di deployment

Sestante è un **servizio a sé**, con il proprio `docker-compose` (server + worker + PostgreSQL,
dal compose ufficiale di Authentik, che non usa più Redis), esposto su
`auth.agescicampania.net` dal reverse proxy Caddy comune (D-09). Non condivide database né
processi con nessuna piattaforma — questo
è il punto centrale della decisione presa nella sessione precedente (§8bis.1 del documento
Bussola): un problema in una piattaforma non deve poter compromettere l'accesso alle altre.

Ogni piattaforma (Plancia, Tana, Bussola, Catello, future) resta un progetto Django indipendente,
con il proprio database, che si limita a **fidarsi** dell'identità e dei ruoli globali
dichiarati da Sestante.

## 4. Modello di configurazione in Authentik

Per ogni piattaforma collegata si crea in Authentik una coppia **Provider + Application**
(terminologia Authentik: il Provider definisce la configurazione OAuth2/OIDC — redirect URI,
scope, chiavi di firma; l'Application è ciò che viene assegnato agli utenti/gruppi per
l'accesso):

- `Provider: Plancia` / `Application: Plancia`
- `Provider: Tana` / `Application: Tana`
- `Provider: Bussola` / `Application: Bussola`
- `Provider: Catello` / `Application: Catello`

La configurazione è un blueprint per piattaforma, `blueprints/provider-<slug>.yaml`; il contratto
verso le piattaforme è [`docs/INTEGRAZIONE-SSO.md`](docs/INTEGRAZIONE-SSO.md).

**Ruoli globali come Gruppi**: si creano due Gruppi Authentik, es. `admin-multipiattaforma` e
`segreteria`. Authentik include già di serie un claim `groups` nel token (tramite lo scope
`profile`); ogni piattaforma, al login, legge questo claim e riconosce se l'utente appartiene
a uno di quei due gruppi, applicando i permessi corrispondenti **senza bisogno che la
piattaforma stessa gestisca l'assegnazione** — è tutta e sola responsabilità di chi amministra
Sestante.

**Non serve** creare in Authentik un gruppo per ogni ruolo locale (PGV, CRP, CSQ, ADMIN locale
di Plancia, ecc.): quei ruoli restano dati e decisioni della singola piattaforma, come deciso
in precedenza.

## 5. Integrazione lato client (ogni piattaforma)

Le piattaforme usano già `django-allauth`. Si aggiunge il provider OIDC generico di allauth,
puntato all'endpoint di discovery di Sestante
(`https://auth.agescicampania.net/application/o/<slug-piattaforma>/.well-known/openid-configuration`).

Flusso al login:
1. L'utente sceglie "Accedi con SSO AGESCI Campania" sulla piattaforma.
2. Redirect a Sestante; se ha già una sessione valida lì, non rivede alcuna schermata di
   login (autenticazione silenziosa) — è l'esperienza "salto da una piattaforma all'altra"
   richiesta.
3. Al ritorno, la piattaforma riceve l'id_token con i claim `groups` (per i ruoli globali) e
   l'identità (email, codice socio se mappato come attributo).
4. **Provisioning al primo accesso**: se l'utente non esiste ancora localmente, la piattaforma
   lo crea automaticamente, **senza alcun ruolo locale** — chi ha i permessi per farlo
   (segreteria/admin locale) glielo assegna in un secondo momento, esattamente come oggi.
5. Ad ogni login successivo, la piattaforma aggiorna solo lo stato dei ruoli globali dal
   claim `groups`; il ruolo locale non viene mai toccato dal flusso SSO.

**MFA**: si sposta a vivere solo su Sestante. Le piattaforme non richiedono più MFA in
autonomia — altrimenti l'SSO non elimina davvero il re-login (D-06). Sestante la chiede sempre: anche
dopo Google o Apple (D-18) e nel recupero della password (D-19).

## 6. Il modulo di consultazione cross-piattaforma (in Bussola)

Authentik conosce gli utenti e i **ruoli globali**, ma non sa nulla dei **ruoli locali** di
ciascuna piattaforma — quelli restano nei rispettivi database. Il modulo che Andrea ha chiesto
resta quindi un pannello su misura, non qualcosa che Authentik offre già pronto:

- **Fonte 1 — Authentik**: elenco utenti registrati, stato (attivo/sospeso), appartenenza ai
  gruppi globali (`admin-multipiattaforma`, `segreteria`), tramite l'**API di amministrazione**
  di Authentik (autenticata con un token di servizio dedicato, permessi in sola lettura dove
  possibile).
- **Fonte 2 — ogni piattaforma**: un endpoint interno (`/api/sso/ruoli-locali/`, già previsto
  nel documento Bussola) che riporta i ruoli locali assegnati a ciascun utente su quella
  piattaforma.
- Il modulo in Bussola aggrega le due fonti per dare la vista "utente → ruolo per piattaforma"
  richiesta. Le **azioni di scrittura** (assegnare/revocare un ruolo globale) passano
  dall'API di Authentik, non da uno storage locale in Bussola — Bussola resta un pannello di
  consultazione/comando, non la fonte di verità.

## 7. Migrazione degli utenti esistenti

Plancia ha già utenti reali con account `django-allauth` locali (email, MFA, eventuali social
provider collegati); Catello non è mai stato in produzione e non ha utenti da migrare.
Passare all'SSO richiede una strategia di
riconciliazione, non un semplice switch:

- **Collegamento per email**: al primo login SSO su una piattaforma esistente, se l'email
  restituita da Sestante corrisponde a un account locale già esistente, si collega l'identità
  SSO a quell'account (invece di crearne uno nuovo) — il ruolo locale già assegnato resta
  intatto.
- **Popolamento iniziale di Sestante**: gli utenti vanno comunque creati/importati in Authentik
  prima del rollout (es. da un export delle anagrafiche esistenti) — è un'attività operativa a
  sé (`TODO.md`, § 3).
- **Periodo di transizione**: ha senso mantenere il login locale (email+password/MFA) attivo
  in parallelo all'SSO per un periodo, non disattivarlo di colpo, per non bloccare fuori
  nessuno in caso di problemi di configurazione.

## 8. Sicurezza

- Client secret di ogni Provider Authentik trattati come segreti, mai committati.
- Comunicazione Sestante↔piattaforme solo HTTPS.
- Il token di servizio usato dal modulo di Bussola per leggere l'API di Authentik ha permessi
  minimi necessari (sola lettura su utenti/gruppi), non un token amministrativo pieno.
- Backup del database di Sestante trattato con la massima priorità: è la fonte di verità per
  l'accesso a *tutte* le piattaforme (D-10).

## 9. Roadmap a fasi

- **Fase 0 — Deploy di Sestante**: docker-compose dedicato, dominio proprio, primo
  amministratore, configurazione base (senza ancora nessuna piattaforma collegata).
- **Fase 1 — Prima integrazione pilota**: una sola piattaforma (Plancia, D-04) collegata
  come client OIDC, per validare il pattern end-to-end (login, provisioning, claim dei ruoli
  globali) prima di estenderlo.
- **Fase 2 — Migrazione utenti esistenti** sulla piattaforma pilota, con collegamento per email
  e periodo di transizione (§7).
- **Fase 3 — Estensione alle altre piattaforme**: Tana, Catello (mai stato in produzione, quindi
  integrazione diretta senza migrazione utenti) e Bussola nel suo scaffold da zero, che nasce
  quindi già "SSO-ready" invece di dover essere ritoccata.
- **Fase 4 — Modulo di consultazione cross-piattaforma** in Bussola (§6).

## 10. Decisioni

Codici stabili `D-xx`: non si riusano e non si rinumerano. Una decisione superata resta in elenco
con il rimando a quella nuova. Le decisioni da D-01 a D-08 sono del progetto iniziale (entro il
2026-07-01), scritte senza data propria. Le modifiche le approva chi ha in carico il progetto.

| Codice | Data | Decisione | Dettagli |
|---|---|---|---|
| D-01 | iniziale | L'Identity Provider è **Authentik** configurato, non un'app Django propria | § 2 |
| D-02 | iniziale | Il nome è **Sestante** | — |
| D-03 | iniziale, dominio dal 2026-11-13 | Il dominio è `auth.agescicampania.net`. `agescicampania.org` è abbandonato per un problema con il registrar, prima della produzione: host, URL ed email sono tutti su `.net` | — |
| D-04 | iniziale | Piattaforma pilota: **Plancia**. Ha utenti reali; Catello non è mai stato in produzione, quindi non verificherebbe il flusso in condizioni vere | § 9 |
| D-05 | iniziale | Ruoli globali come gruppi Authentik `admin-multipiattaforma` e `segreteria`, nel claim `groups`. I ruoli locali restano alle piattaforme | § 4 |
| D-06 | iniziale | La MFA vive solo su Sestante: le piattaforme collegate non la richiedono di nuovo | § 5 |
| D-07 | iniziale | Transizione di **60 giorni** sulla piattaforma pilota. Il login locale si disattiva solo dopo aver verificato che tutti gli utenti attivi abbiano fatto almeno un login SSO riuscito: non è una scadenza a calendario | § 7 |
| D-08 | iniziale | Amministrano Sestante **2-3 persone** con account nominali, mai un solo account. `akadmin` non si usa nel lavoro quotidiano | [`docs/installazione.md`](docs/installazione.md) |
| D-09 | 2026-11-12 | Installazione da zero su un server dedicato, dietro il proxy Caddy di `agesci-campania-web-frontend`. Niente migrazione dalla vecchia istanza, usata solo per prove | § 3 |
| D-10 | 2026-11-16 | Backup notturno sul server, copiato dal NAS che lo **scarica**: il server non può cancellare le copie | [`docs/BACKUP.md`](docs/BACKUP.md) |
| D-11 | 2026-11-16 | La segreteria regionale gestisce gli utenti con il gruppo `gestione-utenti`: crea utenti e assegna solo i ruoli globali, senza permessi sugli amministratori | [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) |
| D-12 | 2026-11-17 | Accesso con Google e Apple solo per chi ha già un account, collegato per email: nessuna registrazione automatica | [`docs/MFA-GOOGLE-APPLE.md`](docs/MFA-GOOGLE-APPLE.md) |
| D-13 | 2026-11-17 | ~~Con Google e Apple vale la MFA del provider: Sestante non chiede il proprio secondo fattore.~~ **Superata da D-18** | [`docs/MFA-GOOGLE-APPLE.md`](docs/MFA-GOOGLE-APPLE.md) |
| D-14 | 2026-11-17 | L'immagine del profilo la carica l'utente su Sestante; le piattaforme la leggono con lo scope `avatar` | [`docs/INTEGRAZIONE-SSO.md`](docs/INTEGRAZIONE-SSO.md) § 5.1 |
| D-15 | 2026-11-18 | Le piattaforme possono invitare persone nuove. L'account creato vale solo per la piattaforma che ha invitato; l'invito ha una scadenza e non è monouso; l'email la manda la piattaforma | [`docs/INVITI-PIATTAFORME.md`](docs/INVITI-PIATTAFORME.md) |
| D-16 | 2026-11-18 | Nessuna email di verifica nell'iscrizione su invito: vale come prova l'aver ricevuto il link | [`docs/INVITI-PIATTAFORME.md`](docs/INVITI-PIATTAFORME.md) |
| D-17 | 2026-12-30 | Il nome degli archivi di backup segue il contratto del frontend; la versione di Authentik sta nel file `versione` dentro l'archivio | [`docs/BACKUP.md`](docs/BACKUP.md) |
| D-18 | 2026-12-31 | Dopo Google e Apple Sestante chiede sempre il proprio secondo fattore, a tutti: Google non garantisce di averne usato uno e i ruoli che vedono dati di minorenni li conoscono solo le piattaforme (§ 8 delle linee guida). La passkey vale da sola per entrambi i passaggi | [`docs/MFA-GOOGLE-APPLE.md`](docs/MFA-GOOGLE-APPLE.md) |
| D-19 | 2026-12-31 | Il recupero della password via email chiede il secondo fattore prima della nuova password. Chi li ha persi tutti si rivolge a un amministratore | [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) |
| D-20 | 2026-12-31 | Niente Gravatar: senza un'immagine caricata si mostra l'emblema AGESCI Campania. Nessun dato degli utenti va a servizi esterni per le immagini | `AVATAR_MODI` in `scripts/_sestante.sh` |
| D-21 | 2026-12-31 | Per Sestante il titolare dei dati è AGESCI nazionale; AGESCI Campania li tratta su sua delega. Contatto: segreg@campania.agesci.it | [`resources/privacy.html`](resources/privacy.html) |

---

*Stato delle fasi: tabella «Stato e fasi» in `CLAUDE.md`. Lavori aperti: `TODO.md`.*
