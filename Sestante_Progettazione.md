# Sestante — Identity Provider SSO per le piattaforme AGESCI Campania
### Documento di progettazione

> Documento di **architettura e progettazione**, non di implementazione. Le decisioni sono
> numerate al § 10.
> **Sestante** è uno strumento di navigazione, coerente col filo nautico di Plancia.
> Decisione di partenza: adottiamo **Authentik** come Identity Provider invece di costruire un
> provider OIDC custom in Django. Questo documento disegna come Authentik si inserisce
> nell'ecosistema AGESCI Campania (Plancia, Tana, futuri), non come funziona
> Authentik internamente (per quello, la documentazione ufficiale resta la fonte primaria).

---

## 1. Obiettivo

Un utente che si autentica su una piattaforma (es. Plancia) non deve ripetere il login
passando a un'altra (es. Tana). Ogni piattaforma mantiene comunque i propri ruoli locali
specifici (PGV/CRP/CSQ in Plancia, ruoli della base in Tana, ecc.). Due ruoli sono invece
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
  Plancia
- Provider OIDC/OAuth2 certificato, con gestione utenti, gruppi, MFA e API di
  amministrazione già pronte — non lo costruiamo, lo configuriamo

## 3. Architettura di deployment

Sestante è un **servizio a sé**, con il proprio `docker-compose` (server + worker + PostgreSQL,
dal compose ufficiale di Authentik, che non usa più Redis), esposto su
`auth.agescicampania.net` dal reverse proxy Caddy comune (D-09). Non condivide database né
processi con nessuna piattaforma, ed è il punto centrale della scelta: un problema in una
piattaforma non deve poter compromettere l'accesso alle altre.

Ogni piattaforma (Plancia, Tana, future) resta un progetto Django indipendente,
con il proprio database, che si limita a **fidarsi** dell'identità e dei ruoli globali
dichiarati da Sestante.

## 4. Modello di configurazione in Authentik

Per ogni piattaforma collegata si crea in Authentik una coppia **Provider + Application**
(terminologia Authentik: il Provider definisce la configurazione OAuth2/OIDC — redirect URI,
scope, chiavi di firma; l'Application è ciò che viene assegnato agli utenti/gruppi per
l'accesso):

- `Provider: Plancia` / `Application: Plancia`
- `Provider: Tana` / `Application: Tana`

La configurazione è un blueprint per piattaforma, `blueprints/provider-<slug>.yaml`; il contratto
verso le piattaforme è [`docs/INTEGRAZIONE-SSO.md`](docs/INTEGRAZIONE-SSO.md).

**Ruoli globali come Gruppi**: sono i Gruppi Authentik `admin-multipiattaforma`, `segreteria` e, dal
2027-01-02, `tecnici` (D-33). Authentik include già di serie un claim `groups` nel token (tramite lo scope
`profile`); ogni piattaforma, al login, legge questo claim e riconosce se l'utente appartiene
a uno di quei gruppi, applicando i permessi corrispondenti **senza bisogno che la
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
   claim `groups`; il ruolo locale non viene mai toccato dal flusso SSO. I ruoli globali hanno una
   durata: 4 ore dall'ultima lettura, sospesi dopo 30 giorni (D-34).

**MFA**: si sposta a vivere solo su Sestante. Le piattaforme non richiedono più MFA in
autonomia — altrimenti l'SSO non elimina davvero il re-login (D-06). Sestante la chiede sempre: anche
dopo Google o Apple (D-18) e nel recupero della password (D-19).

## 6. Il modulo di consultazione cross-piattaforma

Un pannello con la vista "utente → ruolo per piattaforma". Doveva stare in Bussola, che non esiste
più: è il modulo «Account e piattaforme» di Timone (D-22). Authentik conosce gli utenti e i **ruoli
globali**, mentre i **ruoli locali** stanno solo nei database delle singole piattaforme, che li comunicano a
Timone secondo `INTEGRAZIONE-RUOLI.md` delle linee guida. Gli account di Sestante Timone li legge con un token
della persona collegata, mai con un account di servizio (D-32).

## 7. Migrazione degli utenti esistenti

Plancia ha già utenti reali con account `django-allauth` locali (email, MFA, eventuali social
provider collegati).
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
- **Fase 3 — Estensione alle altre piattaforme**: Tana e quelle che verranno.
- **Fase 4 — Modulo di consultazione cross-piattaforma**: modulo «Account e piattaforme» di Timone (§6, D-22, D-32).

## 10. Decisioni

Codici stabili `D-xx`: non si riusano e non si rinumerano. Una decisione superata resta in elenco
con il rimando a quella nuova. Le decisioni da D-01 a D-08 sono del progetto iniziale (entro il
2026-07-01), scritte senza data propria. Le modifiche le approva chi ha in carico il progetto.

| Codice | Data | Decisione | Dettagli |
|---|---|---|---|
| D-01 | iniziale | L'Identity Provider è **Authentik** configurato, non un'app Django propria | § 2 |
| D-02 | iniziale | Il nome è **Sestante** | — |
| D-03 | iniziale, dominio dal 2026-11-13 | Il dominio è `auth.agescicampania.net`. `agescicampania.org` è abbandonato per un problema con il registrar, prima della produzione: host, URL ed email sono tutti su `.net` | — |
| D-04 | iniziale | Piattaforma pilota: **Plancia**. Ha utenti reali, quindi verifica il flusso in condizioni vere | § 9 |
| D-05 | iniziale | Ruoli globali come gruppi Authentik `admin-multipiattaforma` e `segreteria`, nel claim `groups`. I ruoli locali restano alle piattaforme | § 4 |
| D-06 | iniziale | La MFA vive solo su Sestante: le piattaforme collegate non la richiedono di nuovo | § 5 |
| D-07 | iniziale | Transizione di **60 giorni** sulla piattaforma pilota. Il login locale si disattiva solo dopo aver verificato che tutti gli utenti attivi abbiano fatto almeno un login SSO riuscito: non è una scadenza a calendario | § 7 |
| D-08 | iniziale | Amministrano Sestante **2-3 persone** con account nominali, mai un solo account. `akadmin` non si usa nel lavoro quotidiano | [`docs/installazione.md`](docs/installazione.md) |
| D-09 | 2026-11-12 | Installazione da zero su un server dedicato, dietro il proxy Caddy di `agesci-campania-web-frontend`. Niente migrazione dalla vecchia istanza, usata solo per prove | § 3 |
| D-10 | 2026-11-16 | Backup notturno sul server, copiato dal NAS che lo **scarica**: il server non può cancellare le copie. Copia sul NAS sostituita da D-26 | [`docs/BACKUP.md`](docs/BACKUP.md) |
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
| D-22 | 2026-12-31 | Catello e Bussola non esistono più: tolti dalle piattaforme da collegare. Il modulo di consultazione dei ruoli, previsto in Bussola, sarà un modulo di Timone; al 2026-12-31 non era in sviluppo, dal 2027-01-01 lo è (D-32) | § 6, § 9 |
| D-23 | 2026-12-31 | Home pubblica su `/` solo per chi non ha il cookie di sessione di Sestante; per gli altri `/` resta di Authentik (login o elenco delle piattaforme) | [`resources/home.html`](resources/home.html), regola nel Caddy del frontend |
| D-24 | 2026-12-31 | Anche gli amministratori di Sestante possono invitare una persona nuova. L'account nasce senza ruoli, che si assegnano a mano dopo l'iscrizione | [`docs/INVITI-PIATTAFORME.md`](docs/INVITI-PIATTAFORME.md) |
| D-25 | 2026-12-31 | In tutto ciò che vedono gli utenti (pagine pubbliche, messaggi, email, guide) il nome è «Piattaforme Regionali AGESCI Campania», lo stesso dichiarato a Google e Apple, coerente con l'emblema; fino al 2026-12-31 era «Piattaforme Regionali Scout Campania»; «Sestante» è il nome interno, usato solo nei documenti tecnici e per chi amministra | [`resources/`](resources), `blueprints/` |
| D-26 | 2026-12-31 | Copia dei backup fuori dal server su un Drive condiviso del Workspace di AGESCI Campania, al posto del NAS che non è disponibile. Cifrata prima dell'invio, con la chiave per aprirla fuori dal server e dal Drive; il service account aggiunge file e non può eliminarli; 90 giorni di conservazione | [`docs/BACKUP.md`](docs/BACKUP.md) |
| D-27 | 2026-12-31 | Dopo l'accesso si vede un elenco delle piattaforme nostro, nello stile della home e in italiano, al posto di quello di Authentik; `/` lo mostra a chi ha la sessione (completa D-23) | [`resources/piattaforme.html`](resources/piattaforme.html), regola nel Caddy del frontend |
| D-28 | 2026-12-31 | Il recupero della password non riattiva mai un account disattivato, nemmeno con un link mandato da un amministratore: si riattiva solo a mano. Fino al 2026-12-31 aprire il link lo riattivava | [`blueprints/flow-recovery.yaml`](blueprints/flow-recovery.yaml), [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) |
| D-29 | 2026-12-31 | Cambiare o recuperare la password scrive solo la password, partendo dai dati aggiornati dell'utente. Un link di recupero vale solo finché l'email dell'account è quella di quando è stato creato | [`blueprints/flow-recovery.yaml`](blueprints/flow-recovery.yaml), [`blueprints/flow-cambio-password.yaml`](blueprints/flow-cambio-password.yaml) |
| D-30 | 2027-01-01 | La segreteria può mandare via email il link di recupero alle persone che gestisce: il ruolo `gestione-utenti` vede il solo stage `default-recovery-email`, mai gli altri | [`blueprints/rbac-gestione-utenti.yaml`](blueprints/rbac-gestione-utenti.yaml) |
| D-31 | 2027-01-01 | Token API di chi è in `gestione-utenti`: avviso agli amministratori quando ne crea o modifica uno, e procedura per un operatore compromesso; nessun blocco sul proxy | [`blueprints/avvisi.yaml`](blueprints/avvisi.yaml), [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) |
| D-32 | 2027-01-01 | Timone legge gli account di Sestante con un token della persona collegata, da un provider separato riservato a `gestione-utenti`: 15 minuti, nessun rinnovo, nessun account di servizio. Il token ha tutti i poteri della persona, non solo la lettura. Gli amministratori di Sestante che sono nel gruppo non sono esclusi: mentre usano la pagina, Timone ha un token con i loro poteri | [`blueprints/provider-timone-account.yaml`](blueprints/provider-timone-account.yaml), [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) |
| D-33 | 2027-01-02 | Nuovo ruolo globale `tecnici`, per la futura pattuglia informatica: apre la pagina Aggiornamenti delle piattaforme e, su Timone, il loro stato; nessun dato di persone. Lo assegnano solo gli amministratori di Sestante, non `gestione-utenti`. Accettato il limite noto di Authentik (un operatore potrebbe assegnarlo con le API): gli amministratori ricevono un avviso con i gruppi in cui la persona si trova | [`blueprints/groups-global.yaml`](blueprints/groups-global.yaml), [`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md) |
| D-34 | 2027-01-02 | I ruoli globali hanno una durata: valgono solo in una sessione aperta con Sestante, al massimo 4 ore dall'ultima lettura di `groups` (5 minuti per avviare o annullare un aggiornamento); dopo 30 giorni senza una nuova lettura sono sospesi anche fuori dalla sessione. La sospensione toglie permessi, mai protezioni dell'account. La applicano le piattaforme: in Sestante non cambia la configurazione | [`docs/INTEGRAZIONE-SSO.md`](docs/INTEGRAZIONE-SSO.md) § 6 |

---

*Stato delle fasi: tabella «Stato e fasi» in `CLAUDE.md`. Lavori aperti: `TODO.md`.*
