# Integrazione di una piattaforma con Sestante (SSO AGESCI Campania)

Istruzioni per chi sviluppa una piattaforma che usa il login SSO di Sestante
(`https://auth.agescicampania.net`), **in particolare per gli agenti Claude Code che lavorano
nei repository delle singole piattaforme** (Plancia, Tana, Timone,
future). Valgono allo stesso modo per una piattaforma nuova e per una già esistente che viene
reinstallata o collegata ex novo. Leggere per intero prima di toccare login, account utente,
ruoli o MFA del progetto.

Sorgente: `docs/INTEGRAZIONE-SSO.md` nel repo
[`AGESCI-Campania/sestante`](https://github.com/AGESCI-Campania/sestante).
Versione sempre aggiornata, leggibile senza autenticazione:
<https://raw.githubusercontent.com/AGESCI-Campania/sestante/main/docs/INTEGRAZIONE-SSO.md>

Va letto **insieme** a `docs/INTEGRAZIONE.md` del repo `agesci-campania-web-frontend`
(reverse proxy, rete Docker, header, script di installazione), pubblico:
<https://raw.githubusercontent.com/AGESCI-Campania/agesci-campania-web-frontend/main/docs/INTEGRAZIONE.md>

---

## 1. Cos'è Sestante e cosa decide

Sestante è un'istanza di [Authentik](https://docs.goauthentik.io) usata come Identity
Provider OIDC unico. Ogni piattaforma resta un progetto indipendente con il proprio database
e **si fida** di identità, MFA e ruoli globali dichiarati da Sestante.

Decisioni già prese (non rimetterle in discussione senza l'utente):

- **Ruoli globali** = gruppi Authentik `admin-multipiattaforma`, `segreteria` e `tecnici`, arrivano nel
  claim `groups`. Si assegnano solo su Sestante, mai dalle piattaforme. Hanno una durata: al massimo 4 ore
  dall'ultima lettura di `groups`; dopo 30 giorni sono sospesi anche fuori dalla sessione (D-34; § 6,
  punto 3).
- **`tecnici`** (ruolo tecnico, D-33; linee guida § 9 e § 10) apre solo la pagina Aggiornamenti della
  piattaforma, con la stessa conferma dell'identità chiesta agli amministratori, e su Timone anche lo stato
  delle piattaforme. Nient'altro: nessun dato di persone, nessuna impostazione, nessuna impersonificazione. Si
  somma agli altri ruoli della persona e si revoca al login se il gruppo non c'è più; alla conferma
  dell'identità si rileggono i gruppi, e per avviare o annullare un aggiornamento la lettura deve avere meno
  di 5 minuti (§ 6, punto 3). Una piattaforma senza pagina Aggiornamenti lo ignora.
- **Ruoli locali** (es. PGV, CRP, CSQ, admin locale…) restano dati della piattaforma: Sestante
  non li conosce e il flusso SSO non li modifica mai.
- **MFA solo su Sestante**: la piattaforma non richiede di nuovo la MFA a chi entra via SSO.
- **Provisioning al primo accesso**: utente sconosciuto → creato in automatico, senza ruoli
  locali (salvo quelli derivati dai ruoli globali); un utente esistente con la stessa email
  viene **collegato**, non duplicato.
- **Transizione**: login locale e SSO convivono. Il login locale di una piattaforma con utenti
  reali si disattiva solo dopo conferma esplicita dell'utente, verificato che tutti gli
  utenti attivi abbiano fatto almeno un login SSO riuscito. Un agente non lo disattiva mai di
  propria iniziativa.

## 2. Chi fa cosa

| Cosa | Dove | Chi |
|---|---|---|
| Provider OIDC + Application in Authentik | `blueprints/provider-<slug>.yaml` nel repo `sestante` | **Sestante**, con la conferma dell'utente (l'agente della piattaforma prepara il contenuto e lo chiede con una issue, § 4) |
| Client ID / secret | generati da Authentik all'applicazione del blueprint | l'utente li copia nel `.env` della piattaforma |
| Codice di login, mappatura ruoli, provisioning | repo della piattaforma | agente della piattaforma |
| Account di servizio e token per gli inviti (facoltativo, § 10) | stesso blueprint della piattaforma | **Sestante**, come sopra; il token lo copia l'utente nella piattaforma: nel `.env` o cifrato nel database (§ 10.1) |
| Blocco Caddy, rete, header proxy | `docs/INTEGRAZIONE.md` del frontend | come da quel documento |

Regole per l'agente della piattaforma:

- **Non modificare il repo `sestante`** e non creare Provider/Application a mano in UI o via
  API: preparare il blueprint (§ 4) e chiederne l'aggiunta con una issue nel repo `sestante`
  (linee guida § 16), mai con segreti nel testo.
- **Mai committare** client secret o altri segreti: vanno nel `.env` della piattaforma
  (escluso da git) e in `.env.template` solo come chiave vuota con un commento. Unica eccezione il token
  degli inviti, che può stare anche cifrato nel database (§ 10.1).
- Non introdurre gestione di password/MFA per gli utenti SSO, né gruppi Authentik per i ruoli
  locali.

## 3. Endpoint

Ogni piattaforma ha un'Application con uno **slug** (es. `plancia`, `bussola`); l'issuer è
per-applicazione:

| Cosa | URL |
|---|---|
| Issuer | `https://auth.agescicampania.net/application/o/<slug>/` |
| Discovery | `https://auth.agescicampania.net/application/o/<slug>/.well-known/openid-configuration` |
| Authorization | `https://auth.agescicampania.net/application/o/authorize/` |
| Token | `https://auth.agescicampania.net/application/o/token/` |
| Userinfo | `https://auth.agescicampania.net/application/o/userinfo/` |
| JWKS | `https://auth.agescicampania.net/application/o/<slug>/jwks/` |
| Logout (RP-initiated) | `https://auth.agescicampania.net/application/o/<slug>/end-session/` |

- Configurare la libreria OIDC con la **discovery** (issuer), non con URL scritti a mano.
- Usare sempre l'URL pubblico `https://auth.agescicampania.net`, anche dal backend che gira
  sullo stesso server: l'alias Docker `sestante-server:9000` darebbe un issuer diverso e la
  validazione dei token fallirebbe. La piattaforma non va collegata alla rete di Sestante.
- Prima di dare per buono un endpoint, verificarlo sulla discovery dell'istanza reale.

## 4. Blueprint da preparare

Dati che servono (chiederli all'utente se non ovvi):

- **slug** e nome visualizzato della piattaforma;
- **redirect URI** esatte (match `strict`), una per ogni dominio di produzione — ricavarle
  dalla libreria effettivamente installata (vedi § 6.1), non a memoria;
- **launch URL**: pagina che avvia il login SSO, usata dall'elenco delle piattaforme di Sestante
  (`resources/piattaforme.html`);
- **descrizione** per lo stesso elenco: una frase, massimo 120 caratteri circa, che dica a chi non
  conosce la piattaforma a cosa serve e per chi è;
- **icona** per lo stesso elenco: la pubblica la piattaforma, non Sestante. Un PNG
  quadrato (192×192 va bene) a un URL HTTPS pubblico, senza login e **senza hash nel nome**:
  deve restare uguale tra un rilascio e l'altro (con `ManifestStaticFilesStorage` e WhiteNoise
  va bene il nome originale, che WhiteNoise continua a servire). Di solito è l'icona PWA o l'apple-touch-icon che la piattaforma ha già. Verificare
  con `curl -I` che risponda 200 `image/png`. Se un giorno l'URL cambia, la piattaforma lo
  scrive nella issue insieme al nuovo blueprint;
- tipo di client: `confidential` (app web con backend, il caso normale) oppure `public` + PKCE
  (SPA o app mobile senza backend);
- eventuali claim extra oltre a `openid profile email`: in particolare se la piattaforma
  mostra la foto dell'utente, lo scope `avatar` (§ 5.1), da aggiungere a `property_mappings`
  con `!Find [authentik_providers_oauth2.scopemapping, [name, "Sestante: avatar"]]`.

Modello (stesso schema del blueprint già validato sull'istanza; va salvato come
`blueprints/provider-<slug>.yaml` e lo aggiunge a `BLUEPRINTS` in `scripts/_sestante.sh`):

```yaml
version: 1
metadata:
  name: Sestante - Provider <Nome>

entries:
  - model: authentik_providers_oauth2.oauth2provider
    id: provider-<slug>
    identifiers:
      name: <Nome> AGESCI Campania
    attrs:
      name: <Nome> AGESCI Campania
      authorization_flow: !Find [authentik_flows.flow, [slug, default-provider-authorization-implicit-consent]]
      invalidation_flow: !Find [authentik_flows.flow, [slug, default-provider-invalidation-flow]]
      client_type: confidential
      grant_types:
        - authorization_code
      sub_mode: hashed_user_id
      redirect_uris:
        - url: "https://<sottodominio>.agescicampania.net/<percorso-callback>"
          matching_mode: strict
      property_mappings:
        - !Find [authentik_providers_oauth2.scopemapping, [name, "authentik default OAuth Mapping: OpenID 'openid'"]]
        - !Find [authentik_providers_oauth2.scopemapping, [name, "authentik default OAuth Mapping: OpenID 'profile'"]]
        - !Find [authentik_providers_oauth2.scopemapping, [name, "authentik default OAuth Mapping: OpenID 'email'"]]
      # client_id e client_secret sono generati da Authentik: l'utente li recupera da
      # Applications → Providers → <Nome> AGESCI Campania e li mette nel .env della piattaforma.

  - model: authentik_core.application
    identifiers:
      slug: <slug>
    attrs:
      name: <Nome> – <descrizione breve>   # come appare nel dashboard, es. "Tana – Prenotazioni Base Aiello"
      slug: <slug>
      provider: !Find [authentik_providers_oauth2.oauth2provider, [name, <Nome> AGESCI Campania]]
      # all: ogni binding deve passare, compreso sestante-accesso-piattaforme (con any un altro
      # binding che passa farebbe entrare anche gli invitati di altre piattaforme)
      policy_engine_mode: all
      meta_launch_url: "https://<sottodominio>.agescicampania.net/<percorso-avvio-login>"
      # Icona nel dashboard: pubblicata dalla piattaforma, URL stabile (vedi sopra)
      meta_icon: "https://<sottodominio>.agescicampania.net/<percorso-icona>.png"
      meta_description: "<A cosa serve e per chi è, in una frase.>"

  # Sempre presente: gli utenti invitati da un'altra piattaforma non entrano (§ 10)
  - model: authentik_policies.policybinding
    identifiers:
      order: 0
      policy: !Find [authentik_policies_expression.expressionpolicy, [name, sestante-accesso-piattaforme]]
      target: !Find [authentik_core.application, [slug, <slug>]]
```

Il binding della policy `sestante-accesso-piattaforme` non è facoltativo, va messo anche se la
piattaforma non usa gli inviti. Se la piattaforma deve invitare persone nuove, al blueprint si
aggiungono anche l'account di servizio e il token (§ 10.1).

`implicit-consent` = nessuna schermata "autorizza l'app": è voluto, sono piattaforme interne.

Ambiente di sviluppo: **non** aggiungere redirect URI `localhost` al Provider di produzione;
se serve provare l'SSO in locale chiedere all'utente (Provider di sviluppo separato o istanza
Authentik locale).

## 5. Claim ricevuti

Con gli scope `openid profile email`:

| Claim | Uso |
|---|---|
| `sub` | identificativo stabile dell'utente, **uguale su tutte le piattaforme** (`sub_mode: hashed_user_id`: è il campo `uid` dell'utente su Authentik). Chiave dell'account social collegato. |
| `email`, `email_verified` | collegamento agli account esistenti, contatto |
| `name`, `given_name`, `preferred_username`, `nickname` | anagrafica di base |
| `groups` | lista dei **nomi** dei gruppi Authentik dell'utente |

- `given_name` contiene nome e cognome insieme, come `name`, e `family_name` di norma non arriva (Authentik
  li manda separati solo se l'account ha quegli attributi, che Sestante non imposta). Per avere i due campi
  separati, la piattaforma divide `name` quando manca `family_name` e permette di correggerli: usare
  `given_name` come nome e ricavare il cognome da `name` ripete il cognome.
- Considerare solo i gruppi noti (`admin-multipiattaforma`, `segreteria`, `tecnici`) e ignorare gli
  altri: l'utente può appartenere anche a gruppi interni di Authentik.
- Leggere i claim dalla risposta `userinfo`, con l'`id_token` come riserva.
- Verificare i claim effettivi con un login di prova (es. stampando i dati dell'account
  social in shell) prima di scrivere logica che ne dipende; in particolare il valore di
  `email_verified` se la libreria lo richiede per il collegamento per email.

### 5.1 Immagine del profilo (scope `avatar`, facoltativo)

Su Sestante l'utente può caricare la propria immagine del profilo. Per riceverla la
piattaforma chiede anche lo scope `avatar`, e il Provider deve avere la mappatura
`Sestante: avatar` (`blueprints/scope-avatar.yaml`).

| Claim `picture` nella risposta `userinfo` | Significato |
|---|---|
| `data:image/<tipo>;base64,…` (JPG, PNG, WebP o GIF, al massimo 512 KB decodificati) | immagine caricata su Sestante |
| URL `https://…` | oggi non arriva più: era Gravatar, tolto da Sestante (D-20). Va comunque gestito (§ 6, punto 7) |
| assente, o un percorso relativo (`/static/…`, l'emblema predefinito di Sestante) | nessuna immagine: usare l'avatar predefinito della piattaforma |

- Il data-URI c'è **solo** nella risposta `userinfo`, mai nell'`id_token` (sarebbe troppo grande).
  Se manca la risposta `userinfo`, o si sta leggendo l'`id_token` come riserva, l'immagine
  **non** va considerata rimossa: si lascia quella che c'è.
- Non mostrare il data-URI direttamente nelle pagine e non tenerlo nel database: decodificarlo
  una volta e salvarlo come file (§ 6, punto 7).

## 6. Comportamento richiesto alla piattaforma

1. Pulsante "**Accedi con SSO AGESCI Campania**" nella pagina di login (affiancato al login
   locale durante la transizione).
2. **Primo login SSO**:
   - esiste un utente locale con la stessa email (confronto case-insensitive) → collegarlo;
   - altrimenti → crearlo, con ruolo locale minimo/nessuno, più quanto derivato dai ruoli
     globali.
3. **Ogni login SSO**: ricalcolare **solo** i ruoli globali da `groups`. Se un ruolo globale
   non c'è più nel claim, va revocato (riportando l'utente al ruolo di default della
   piattaforma). I ruoli locali non si toccano.

   **Durata dei ruoli globali** (D-34, linee guida § 9):
   - I ruoli globali valgono solo in una sessione aperta con Sestante e per al massimo **4 ore**
     dall'ultima lettura di `groups`; poi serve un nuovo passaggio da Sestante. Chi entra con un altro
     metodo non li ha.
   - Per avviare o annullare un aggiornamento la lettura deve avere meno di **5 minuti**.
   - Dopo **30 giorni** senza una nuova lettura il ruolo è sospeso anche fuori dalla sessione (email di
     gestione, ruoli comunicati a Timone) e torna al primo accesso con Sestante.
   - La sospensione toglie permessi, mai protezioni: i controlli che proteggono l'account (chi può
     impersonarlo o modificarlo, come può entrare) contano anche i ruoli globali sospesi o scaduti nella
     sessione.
   - Ruoli locali e superutenti di emergenza non cambiano.
   - Per l'impersonificazione e per chi può assegnare i ruoli locali valgono le regole del § 9 delle linee
     guida, con le relative deroghe.
4. **MFA**: non chiederla a chi è entrato via Sestante **in questa sessione**. Il criterio deve
   essere il metodo di autenticazione della sessione corrente, **non** "l'utente ha un account
   Sestante collegato": altrimenti un utente collegato che entra con password locale salta la
   MFA. Chi usa il login locale resta soggetto alle regole MFA della piattaforma.
5. **Logout**: il logout locale chiude solo la sessione della piattaforma (la sessione su
   Sestante resta, è il senso dell'SSO). Un logout globale via `end-session` si implementa solo
   se l'utente lo chiede.
6. **Utenti senza email** o con email duplicata: rifiutare il login con un messaggio chiaro,
   non creare account parziali.
7. **Immagine del profilo** (solo se la piattaforma mostra foto degli utenti e chiede lo scope
   `avatar`): a ogni login SSO allineare la foto locale a `picture` di `userinfo` (§ 5.1).
   - data-URI → controllare il tipo (solo `image/jpeg|png|webp|gif`) e la dimensione, decodificare
     e salvarla come file della piattaforma; riscriverla solo se è cambiata (confronto di un hash
     salvato insieme alla foto).
   - URL `https://…` → scaricarla (timeout breve, stessi controlli) oppure ignorarla: scelta della piattaforma.
   - assente o percorso relativo → rimuovere la foto **solo se era arrivata da Sestante**; una foto caricata
     dall'utente sulla piattaforma resta. Serve quindi ricordare l'origine della foto.
   - Se l'utente cambia la foto sulla piattaforma, vale fino al login SSO successivo in cui
     Sestante ne invia una diversa da quella già salvata. Meglio però rimandare l'utente a
     Sestante (`https://auth.agescicampania.net/if/user/#/settings`) e togliere il caricamento
     locale per chi entra via SSO.
   - L'allineamento avviene solo al login: una foto cambiata su Sestante appare sulla
     piattaforma al login SSO successivo.
   - Un errore nella foto (formato, dimensione, decodifica) non deve mai bloccare il login:
     registrarlo nel log e proseguire.

### 6.1 Django + django-allauth (caso standard dell'ecosistema)

- `INSTALLED_APPS`: `allauth.socialaccount` e `allauth.socialaccount.providers.openid_connect`.
- Provider id **`sestante`** (stesso nome su tutte le piattaforme):

```python
SOCIALACCOUNT_PROVIDERS = {
    "openid_connect": {
        "SERVERS": [
            {
                "id": "sestante",
                "name": "SSO AGESCI Campania",
                "server_url": "https://auth.agescicampania.net/application/o/<slug>/",
                "APP": {
                    "client_id": env.str("SOCIAL_SESTANTE_CLIENT_ID", default=""),
                    "secret": env.str("SOCIAL_SESTANTE_CLIENT_SECRET", default=""),
                },
                "SCOPE": ["openid", "profile", "email"],  # + "avatar" se serve la foto (§ 5.1)
            }
        ]
    },
}
SOCIALACCOUNT_EMAIL_AUTHENTICATION = True
SOCIALACCOUNT_EMAIL_AUTHENTICATION_AUTO_CONNECT = True
SOCIALACCOUNT_ADAPTER = "<app>.adapters.<Nome>SocialAccountAdapter"
```

- Variabili in `.env.template`: `SOCIAL_SESTANTE_CLIENT_ID=` e `SOCIAL_SESTANTE_CLIENT_SECRET=`
  (vuote, con commento su dove recuperarle).
- **Callback**: con allauth recenti è `/accounts/oidc/sestante/login/callback/`, con versioni
  più vecchie `/accounts/openid_connect/sestante/login/callback/`. Verificarlo sulla versione
  installata (`reverse("openid_connect_callback", kwargs={"provider_id": "sestante"})` in
  `manage.py shell`, o l'elenco URL) prima di scriverlo nella issue del blueprint. Il
  launch URL è il corrispondente `/accounts/oidc/sestante/login/?next=/`; con allauth solo
  headless (`HEADLESS_ONLY`) quell'indirizzo dà 404 e il login parte solo con un POST: serve
  una pagina della piattaforma che lo avvii da sola (es. Plancia dalla 3.1.1: `/accesso/sso`),
  non la pagina di accesso, dove l'utente dovrebbe premere ancora il pulsante. La callback non
  cambia.
- Adapter: `is_auto_signup_allowed` vero solo per `provider == "sestante"` (gli altri social
  login, se presenti, restano solo collegamento a utenti esistenti); `pre_social_login` per il
  collegamento per email e la sincronizzazione dei ruoli globali; `populate_user` per i ruoli
  del nuovo utente. Con allauth ≥ 65.11 `extra_data` è `{"userinfo": {...}, "id_token": {...}}`.
- Foto (scope `avatar`): leggere `extra_data["userinfo"]["picture"]` in `pre_social_login`
  (utenti esistenti) e dopo la creazione dei nuovi (es. segnale `social_account_added` o
  `save_user`). Allauth salva `extra_data` nel database a ogni login, quindi va tolto il
  data-URI (`pop("picture")`, solo se inizia con `data:`) **dopo** averlo letto e **prima**
  del salvataggio, altrimenti ogni account si porta dietro fino a ~700 KB di testo. Tenere
  `picture` quando è un URL.
- MFA con `allauth.mfa`: in un `MFAAdapter` personalizzato, `is_mfa_enabled` restituisce
  `False` solo durante il login in corso se tra i metodi della sessione
  (`request.session["account_authentication_methods"]`) c'è
  `{"method": "socialaccount", "provider": "sestante"}`; eventuali middleware che forzano
  l'attivazione della MFA devono usare lo stesso criterio (§ 6 punto 4).
- Impostazioni proxy (`SECURE_PROXY_SSL_HEADER`, `CSRF_TRUSTED_ORIGINS`, …) come da
  `docs/INTEGRAZIONE.md` del frontend § 2.5: se sono sbagliate allauth genera callback
  `http://` e Sestante le rifiuta (`redirect_uri` non corrispondente).

Implementazione di riferimento già funzionante: Plancia, `apps/accounts/adapters.py` e
`apps/accounts/middleware.py` nel repo
[`AGESCI-Campania/plancia`](https://github.com/AGESCI-Campania/plancia). Prenderla
come esempio, adattando nomi di ruoli e modelli; per la MFA seguire § 6 punto 4, non la
verifica sull'esistenza dell'account collegato.

### 6.2 Altri stack

Usare una libreria OIDC certificata/matura con discovery, flusso **authorization code**
(con PKCE se il client è pubblico, consigliato comunque), `state` e `nonce`, validazione di
firma, `iss` e `aud` dell'`id_token`. Niente implicit flow, niente password grant.

## 7. Installazione sul server

Ogni piattaforma, anche quelle esistenti reinstallate da zero, segue la stessa sequenza:

1. Procedura del frontend (`docs/INTEGRAZIONE.md` § 4): DNS, clone in `/opt/<repo>`,
   `scripts/installa.sh`, blocco `caddy/sites/<progetto>.caddy`.
2. Chiesto con una issue nel repo `sestante` (§ 2), il blueprint `provider-<slug>.yaml` viene aggiunto o
   aggiornato lì; poi l'utente lancia `scripts/aggiorna.sh` di Sestante.
3. L'utente copia client id e secret nel `.env` della piattaforma. Si trovano in
   <https://auth.agescicampania.net/if/admin/#/core/providers> → `<Nome> AGESCI Campania` →
   modifica. Le istruzioni di installazione della piattaforma devono indicare questo passo
   (con quel percorso e i nomi delle variabili); `installa.sh` della piattaforma deve
   elencarli tra i passi manuali residui se sono vuoti, e l'app deve avviarsi anche senza
   (pulsante SSO nascosto o disabilitato), non andare in errore.
4. Login SSO di prova end-to-end, con un utente nuovo e uno già esistente (collegamento per
   email), uno nel gruppo `segreteria` e uno senza gruppi.

Sestante **non** è una dipendenza d'avvio della piattaforma (niente `After=sestante.service`
nella unit systemd): serve solo a runtime, al momento del login.

## 8. Checklist per l'agente della piattaforma

- [ ] provider OIDC con id `sestante`, discovery su `https://auth.agescicampania.net/application/o/<slug>/`
- [ ] client id/secret solo da variabili d'ambiente, chiavi vuote in `.env.template`
- [ ] callback verificata sulla libreria installata e comunicata nella issue con il blueprint (§ 4)
- [ ] nome (`Nome – di cosa si tratta`), descrizione e icona per l'elenco delle piattaforme (`name`, `meta_description`, `meta_icon`, § 4), URL dell'icona stabile e pubblico
- [ ] collegamento per email degli utenti esistenti, provisioning dei nuovi
- [ ] sincronizzazione dei soli ruoli globali da `groups`, con revoca; ruoli locali intatti
- [ ] durata dei ruoli globali (§ 6, punto 3): solo in sessioni aperte con Sestante, 4 ore dall'ultima
      lettura di `groups`, 5 minuti per avviare o annullare un aggiornamento, sospesi dopo 30 giorni
- [ ] i controlli che proteggono l'account contano anche i ruoli globali sospesi o scaduti
- [ ] impersonificazione e assegnazione dei ruoli locali conformi al § 9 delle linee guida
- [ ] nessuna MFA ripetuta per le sessioni SSO, MFA invariata per il login locale
- [ ] se la piattaforma mostra foto degli utenti: scope `avatar` e allineamento della foto (§ 6, punto 7)
- [ ] login locale ancora attivo (transizione)
- [ ] header proxy e impostazioni HTTPS conformi a `INTEGRAZIONE.md` del frontend
- [ ] nessun riferimento residuo a `agescicampania.org` (issuer, redirect, email)
- [ ] guida utente della piattaforma aggiornata (come si entra con SSO, cosa cambia per la MFA)
- [ ] se la piattaforma invita persone nuove: inviti come da § 10, token in `.env` o cifrato nel
      database (§ 10.1)

## 9. Registro applicazioni

| Piattaforma | Slug | Redirect URI | Blueprint | Stato |
|---|---|---|---|---|
| Plancia – Guidoncini Verdi Campania | `plancia` | `https://plancia.agescicampania.net/accounts/oidc/sestante/login/callback/` | `provider-plancia.yaml` | attivo da Plancia 3.0.0; immagine del profilo (scope `avatar`) da 3.0.4; inviti (§ 10): non usati (inviti locali di Plancia) |
| Tana – Prenotazioni Base Aiello | `tana` | `https://baseaiello.agescicampania.net/accounts/oidc/sestante/login/callback/` | `provider-tana.yaml` | attivo, per ora in modalità demo; immagine del profilo (scope `avatar`) da Tana v1.0.6; inviti (§ 10): in uso con l'account `svc-tana` |
| Timone – Amministrazione regionale | `timone` | `https://segreteria.agescicampania.net/accounts/oidc/sestante/login/callback/` | `provider-timone.yaml` | attivo dal 2027-01-01; immagine del profilo (scope `avatar`); inviti (§ 10): con l'account `svc-timone` |
| Timone – Account e piattaforme | `timone-account` | `https://segreteria.agescicampania.net/account/ritorno/` | `provider-timone-account.yaml` | non è un accesso: dà a Timone un token di 15 minuti per leggere gli account con i permessi della persona collegata, solo per `gestione-utenti` (D-32). Scheda nascosta. Attivo dal 2027-01-01 |

Aggiornare la tabella (nel repo `sestante`) a ogni nuova piattaforma collegata.

## 10. Inviti dalla piattaforma (facoltativo)

Serve quando chi ha un ruolo locale sulla piattaforma (es. il responsabile della base su Tana)
deve dare accesso a una persona che non ha ancora un account Sestante. La piattaforma chiede a
Sestante un **invito** per quell'email e manda alla persona il link. La persona crea l'account
(password e secondo fattore) e al primo login SSO la piattaforma la collega per email (§ 6
punto 2). Funzionamento lato Sestante: `docs/INVITI-PIATTAFORME.md`.

**L'account creato da un invito vale solo per la piattaforma che l'ha chiesto.** Sestante ricava
la piattaforma dal token usato, non dai dati inviati, e nega a quell'utente l'accesso alle altre
piattaforme. Solo la segreteria di Sestante può allargarlo.

### 10.1 Cosa preparare

Nel blueprint della piattaforma (§ 4), dopo il binding della policy. Il ruolo è **uno per
piattaforma**: i permessi sugli inviti creati vanno al ruolo, quindi con un ruolo condiviso le
piattaforme vedrebbero e revocherebbero gli inviti altrui. Sestante accetta un invito solo se
l'account che l'ha creato ha il ruolo `inviti-<slug>` della piattaforma di `attributes.piattaforma`.
Esempio completo, già validato: `blueprints/provider-tana.yaml`.

```yaml
  - model: authentik_rbac.role
    id: ruolo-inviti-<slug>
    identifiers:
      name: inviti-<slug>
    attrs:
      permissions:
        - authentik_stages_invitation.add_invitation

  # Vista e revoca dei soli inviti creati dalla piattaforma
  - model: authentik_rbac.initialpermissions
    identifiers:
      name: inviti-<slug> - inviti creati
    attrs:
      role: !KeyOf ruolo-inviti-<slug>
      permissions:
        - !Find [auth.permission, [content_type__app_label, authentik_stages_invitation], [codename, view_invitation]]
        - !Find [auth.permission, [content_type__app_label, authentik_stages_invitation], [codename, delete_invitation]]

  # Vista del flusso di iscrizione, per leggerne il pk (§ 10.2)
  - model: authentik_flows.flow
    identifiers:
      slug: sestante-iscrizione-invito
    permissions:
      - permission: authentik_flows.view_flow
        role: !KeyOf ruolo-inviti-<slug>

  - model: authentik_core.user
    id: svc-<slug>
    identifiers:
      username: svc-<slug>
    attrs:
      name: <Nome> - inviti
      type: service_account
      path: servizi/piattaforme
      is_active: true
      attributes:
        piattaforma: <slug>          # uguale allo slug dell'applicazione
      roles:
        - !KeyOf ruolo-inviti-<slug>

  # La chiave la genera Authentik: l'utente la copia nella piattaforma (vedi sotto)
  - model: authentik_core.token
    identifiers:
      identifier: svc-<slug>-inviti
    attrs:
      user: !KeyOf svc-<slug>
      intent: api
      expiring: false
      description: <Nome> - creazione degli inviti su Sestante
```

Nella piattaforma il token sta in uno di questi due posti, mai in chiaro altrove:

- **in `.env`**: variabile `SESTANTE_INVITI_TOKEN=` vuota in `.env.template`, con un commento che dice
  dove recuperarla;
- **cifrato nel database**: lo inserisce dal sito un amministratore della piattaforma e dopo non viene
  più mostrato. La chiave di cifratura sta fuori dal database.

Si recupera da <https://auth.agescicampania.net/if/admin/#/core/tokens>, token
`svc-<slug>-inviti`, copia. Senza token la piattaforma funziona lo stesso e non crea inviti:
assegna il ruolo locale e mostra a chi lo assegna che la persona deve farsi creare l'account
dalla segreteria.

### 10.2 Chiamate

Sempre all'**URL pubblico** `https://auth.agescicampania.net` (mai l'alias Docker), con
`Authorization: Bearer <token degli inviti>`.

1. **pk del flusso** di iscrizione (si può tenere in cache):
   `GET /api/v3/flows/instances/sestante-iscrizione-invito/` → campo `pk`.
2. **Creazione dell'invito**:

```
POST /api/v3/stages/invitation/invitations/
{
  "name": "<slug>-<stringa casuale>",       # solo lettere, numeri, - e _
  "flow": "<pk del punto 1>",
  "single_use": false,
  "expires": "<adesso + 7 giorni, ISO 8601 con fuso>",
  "fixed_data": {
    "email": "persona@example.org",
    "username": "persona@example.org",
    "name": "Nome Cognome",
    "attributes.invito": {"piattaforma": "<slug>", "richiesto_da": "responsabile@example.org"}
  }
}
```

   La risposta (201) contiene `pk`, cioè il token dell'invito.
3. **Revoca** (es. ruolo tolto prima che la persona si iscriva):
   `DELETE /api/v3/stages/invitation/invitations/<pk>/`. Una piattaforma vede e revoca solo i
   propri inviti.

Regole:

- In `fixed_data` sono ammesse **solo** `email`, `username` (uguale all'email), `name` (se noto)
  e `attributes.invito`. Con qualunque altra chiave, gruppi compresi, l'invito viene rifiutato
  quando la persona apre il link.
- `expires` è obbligatoria, al massimo 31 giorni. Consigliati 7.
- `single_use: false`: se la persona chiude la pagina a metà può riaprire lo stesso link. Una
  volta creato l'account, il link non funziona più.
- La creazione dell'invito riesce anche se l'email ha già un account Sestante: la piattaforma
  non può saperlo, perché non vede gli utenti. In quel caso, quando la persona apre il link,
  Sestante le dice di entrare con «Accedi con SSO AGESCI Campania». Per la piattaforma non
  cambia niente: il collegamento per email le dà il ruolo comunque.

### 10.3 Email alla persona

La manda **la piattaforma**, con il suo testo («X ti ha dato accesso a <Nome> come …»). Contiene:

- il link `https://auth.agescicampania.net/if/flow/sestante-iscrizione-invito/?itoken=<pk dell'invito>`
  e la sua scadenza;
- cosa succede dopo: si sceglie una password e si configura un secondo fattore (app di
  autenticazione o passkey), poi si entra nella piattaforma con «Accedi con SSO AGESCI Campania»;
- per chi ha già un account Sestante con quell'email: nessun link da usare, basta entrare con SSO.

### 10.4 Comportamento richiesto alla piattaforma

1. Solo chi ha il permesso locale previsto dalla piattaforma può invitare, e può assegnare solo
   **ruoli locali**. I ruoli globali restano quelli del claim `groups`, decisi su Sestante.
2. Prima di creare l'invito: utente locale pre-registrato con quell'email (senza password
   locale) e ruolo assegnato. Poi l'invito, poi l'email.
3. Errore della chiamata (4xx/5xx o Sestante non raggiungibile): messaggio a chi invitava,
   nessun nuovo tentativo automatico. Ruolo e pre-registrazione restano. Da registrare nel log:
   stato HTTP e corpo della risposta, **mai** il token.
4. Tenere il `pk` dell'invito accanto alla pre-registrazione, per revocarlo se il ruolo viene
   tolto prima dell'iscrizione e per rimandare l'email (stesso link finché non scade, altrimenti
   un invito nuovo).
5. Un invitato che prova a entrare in un'altra piattaforma riceve il diniego da Sestante.
   Quella piattaforma non deve gestire niente.
