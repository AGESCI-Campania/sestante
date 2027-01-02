# Installazione e aggiornamento di Sestante sul server

Questa guida serve a installare Sestante (Authentik) su un server Ubuntu 26.04 e a tenerlo
aggiornato.

Convenzioni:

- `<admin>`: l'utente con sudo con cui si entra sul server;
- `agesci`: l'utente di servizio delle piattaforme, senza sudo, che può usare Docker;
- `<server>`: nome o indirizzo del server;
- **[admin]**: comandi da eseguire come `<admin>`;
- **[agesci]**: comandi da eseguire dentro `sudo -iu agesci`.

## Prerequisiti

- Docker con Compose v2, `git`, `openssl`.
- L'utente `agesci` esiste ed è nel gruppo `docker`.
- Il reverse proxy Caddy del repo
  [agesci-campania-web-frontend](https://github.com/AGESCI-Campania/agesci-campania-web-frontend)
  è installato e attivo. Crea la rete Docker `agesci-proxy`. Le regole sono nel suo
  [INTEGRAZIONE.md](https://github.com/AGESCI-Campania/agesci-campania-web-frontend/blob/main/docs/INTEGRAZIONE.md).
- Il DNS di `auth.agescicampania.net` punta al server.
- Le porte 80 e 443 sono aperte.

Controlli [admin]:

```bash
systemctl is-active agesci-campania-web-frontend                   # active
sudo -iu agesci docker network inspect agesci-proxy >/dev/null && echo rete-ok
dig +short auth.agescicampania.net                                 # indirizzo del server
ls /opt/agesci-campania-web-frontend/caddy/sites/sestante.caddy    # il file deve esistere
```

## Installazione

### 1. Cartella e clone

[admin]

```bash
sudo install -d -o agesci -g agesci /opt/sestante
```

[agesci] Il repo è pubblico: non servono credenziali GitHub.

```bash
git clone https://github.com/AGESCI-Campania/sestante.git /opt/sestante
cd /opt/sestante
git log --oneline -1          # deve corrispondere all'ultimo commit su GitHub
```

### 2. Script di installazione

[agesci]

```bash
cd /opt/sestante
AUTHENTIK_BOOTSTRAP_EMAIL=<email-amministratore> scripts/installa.sh
```

Senza la variabile, lo script chiede l'email. Lo script:

- crea `.env` da `.env.template`, con segreti nuovi e permessi `600`;
- crea le cartelle `data/`, `certs/`, `custom-templates/` e `secrets/`;
- scarica le immagini, avvia i servizi e aspetta che siano `healthy` (fino a 10 minuti);
- applica i blueprint, imposta gli avatar e i permessi della segreteria;
- installa le unit systemd, oppure stampa i comandi per l'amministratore (punto 4);
- cancella la password iniziale da `.env` e la stampa a video.

**Annotare subito la password di `akadmin`**: viene mostrata una sola volta.

Se lo script si ferma prima della fine, correggere l'errore e rilanciarlo: non rigenera `.env` e,
quando arriva in fondo, stampa la password iniziale e la cancella da `.env`.

### 3. Permessi di `data/`

Il container `server` non gira come root. Deve poter scrivere in `data/`, dove finiscono i file
caricati dall'interfaccia (per esempio le icone).

[agesci]

```bash
cd /opt/sestante
docker compose exec -T server sh -c 'touch /data/.prova && rm /data/.prova' && echo scrittura-ok
```

Se fallisce, leggere l'utente del container:

```bash
docker compose exec server id          # di norma uid 1000
```

[admin] Assegnare la cartella a quell'utente:

```bash
sudo chown -R 1000:1000 /opt/sestante/data
```

`data/` è esclusa da git: cambiare il proprietario non disturba gli aggiornamenti. Lanciare poi
[agesci] `scripts/backup.sh` per controllare che il backup riesca ancora a leggerla.

### 4. Unit systemd e timer [admin]

| Unit | Cosa fa |
|---|---|
| `sestante.service` | avvia Sestante al boot, dopo il reverse proxy |
| `sestante-backup.timer` | backup ogni notte alle 03:30 ([BACKUP.md](BACKUP.md)) |
| `sestante-permessi.timer` | ogni ora, permessi della segreteria ([GESTIONE-UTENTI.md](GESTIONE-UTENTI.md)) |

`agesci` non ha sudo, quindi `installa.sh` non le installa: stampa un comando `sudo bash -c '…'`
per ciascuna. Copiare i tre comandi dall'output ed eseguirli come `<admin>`. Fa fede l'output.
Quello per il servizio è:

```bash
sudo bash -c 'cd /opt/sestante && source scripts/_comune.sh && installa_servizio_systemd sestante agesci-campania-web-frontend.service'
```

I due timer si installano anche così:

```bash
sudo bash -c 'cd /opt/sestante && source scripts/_comune.sh && source scripts/_sestante.sh && installa_backup_systemd && installa_permessi_systemd'
```

Controlli:

```bash
systemctl is-enabled sestante sestante-backup.timer sestante-permessi.timer   # tre "enabled"
systemctl list-timers 'sestante-*'
```

Ripetere i comandi ogni volta che `aggiorna.sh` mostra lo stesso avviso.

## Verifiche

Non serve toccare Caddy: `caddy/sites/sestante.caddy` punta a `sestante-server:9000`, l'alias
di Sestante sulla rete `agesci-proxy`.

[admin]

```bash
# Authentik risponde sul server (porta di debug, solo locale)
curl -fsS http://127.0.0.1:9000/-/health/ready/ && echo authentik-ok
# raggiungibile dalla rete del proxy
sudo -iu agesci docker run --rm --network agesci-proxy curlimages/curl \
  -fsS http://sestante-server:9000/-/health/live/ && echo rete-ok
# dall'esterno: risposta 302, certificato valido
curl -I https://auth.agescicampania.net
curl -fsS https://auth.agescicampania.net/application/o/plancia/.well-known/openid-configuration \
  | head -c 300
```

L'`issuer` deve essere `https://auth.agescicampania.net/application/o/plancia/`, con `https`.

Se il certificato manca (per esempio perché il DNS è stato cambiato dopo l'avvio di Caddy),
guardare i log [agesci]:

```bash
cd /opt/agesci-campania-web-frontend && docker compose logs --tail 50 caddy
```

Se serve, lanciare `scripts/aggiorna.sh` del frontend.

## Configurazione dopo l'installazione

Gli indirizzi dell'amministrazione sono indicati per intero, per non dipendere dai nomi dei
menu.

### 1. Email

Sestante invia email per il recupero della password e le notifiche. Serve una casella SMTP
dell'associazione. Sono possibili due strade. In entrambe conviene una password per le app
dedicata a Sestante, che si può revocare senza fermare altri servizi. La si crea su
<https://myaccount.google.com/apppasswords> (serve la verifica in due passaggi).

[agesci] Compilare la sezione "Email globale" di `/opt/sestante/.env`, senza commenti sulla
stessa riga dei valori.

**A. SMTP di Gmail**, con la casella stessa come mittente:

```
AUTHENTIK_EMAIL__HOST=smtp.gmail.com
AUTHENTIK_EMAIL__PORT=587
AUTHENTIK_EMAIL__USERNAME=sestante@agescicampania.net
AUTHENTIK_EMAIL__PASSWORD=<password-per-le-app>
AUTHENTIK_EMAIL__USE_TLS=true
AUTHENTIK_EMAIL__USE_SSL=false
AUTHENTIK_EMAIL__FROM=sestante@agescicampania.net
```

Gmail riscrive il mittente se non è la casella stessa o un suo alias "Invia come".

**B. Relay SMTP di Google Workspace**, con mittente `no-reply@`:

```
AUTHENTIK_EMAIL__HOST=smtp-relay.gmail.com
AUTHENTIK_EMAIL__PORT=587
AUTHENTIK_EMAIL__USERNAME=<casella-autorizzata-al-relay>
AUTHENTIK_EMAIL__PASSWORD=<password-per-le-app>
AUTHENTIK_EMAIL__USE_TLS=true
AUTHENTIK_EMAIL__USE_SSL=false
AUTHENTIK_EMAIL__FROM=Sestante AGESCI Campania <no-reply@agescicampania.net>
EMAIL_EHLO=<nome-completo-del-server>
```

- Senza `EMAIL_EHLO` il relay può rispondere `421 … (EHLO)`.
- Nella console di Workspace il relay deve ammettere tutti gli indirizzi dei domini
  dell'associazione, altrimenti il mittente `no-reply@` viene rifiutato o riscritto.

Applicare e provare [agesci]. `restart` non basta: i container vanno ricreati.

```bash
cd /opt/sestante
docker compose up -d
docker compose exec worker ak test_email <email-di-prova>
```

L'email deve arrivare. Se l'invio fallisce, l'errore SMTP compare a schermo.

### 2. URL pubblico

`.env` deve contenere `AUTHENTIK_WEB__BASE_URL=https://auth.agescicampania.net` (è già così in
`.env.template`). Altrimenti link e redirect escono sbagliati. Controllare che:

- l'`issuer` della discovery inizi con `https`;
- il link nell'email di "Password dimenticata?" inizi con `https://auth.agescicampania.net/`;
- la pagina di login si carichi senza errori "Mixed Content" nella console del browser.

### 3. Amministratori nominali

Servono 2 o 3 persone, ognuna con il suo account. Mai un solo account e mai account condivisi.

1. Entrare come `akadmin` e configurare il secondo fattore.
2. Creare l'utente in <https://auth.agescicampania.net/if/admin/#/identity/users>:
   username (`<nome.cognome>`), nome completo, email, tipo interno.
3. In <https://auth.agescicampania.net/if/admin/#/identity/groups> aggiungerlo al gruppo
   `authentik Admins`. È questo gruppo che dà l'amministrazione di Sestante.
   `admin-multipiattaforma` è un'altra cosa: è il ruolo di amministratore sulle piattaforme.
4. Dalla pagina dell'utente, inviare il link di recupero via email, così la persona sceglie da
   sé la password.
5. Ogni persona entra, configura il secondo fattore, genera i codici di recupero dalle
   impostazioni e verifica di vedere l'interfaccia di amministrazione.
6. Quando almeno due persone amministrano senza problemi, disattivare `akadmin` (pagina
   utenti → `akadmin` → modifica → togliere "attivo").

In emergenza si può generare un link di accesso temporaneo per un utente [agesci]:

```bash
cd /opt/sestante
docker compose exec worker ak create_recovery_key --help          # unità della durata
docker compose exec worker ak create_recovery_key <durata> <username>
```

Il link vale come una password: usarlo subito e non inviarlo a nessuno.

### 4. Gruppi globali

In <https://auth.agescicampania.net/if/admin/#/identity/groups> devono esserci
`admin-multipiattaforma`, `segreteria` e `tecnici`. Li crea il blueprint. Se mancano [agesci]:

```bash
cd /opt/sestante
docker compose exec worker ak apply_blueprint local/groups-global.yaml
```

Per il gruppo `gestione-utenti` della segreteria regionale: [GESTIONE-UTENTI.md](GESTIONE-UTENTI.md).

### 5. Branding

In una finestra anonima, su <https://auth.agescicampania.net> devono comparire il titolo
"Piattaforme Regionali AGESCI Campania", logo, sfondo, favicon e pulsanti viola.

Se mancano le immagini:

```bash
for f in logo.png favicon.png background.jpeg; do
  curl -s -o /dev/null -w "$f %{http_code}\n" \
    https://auth.agescicampania.net/static/dist/assets/agesci/$f
done
# se non sono tutti 200 [agesci]:
cd /opt/sestante && docker compose exec server ls -l /web/dist/assets/agesci
```

Il branding è in `blueprints/brand.yaml`. Le modifiche fatte a mano nell'interfaccia vengono
sovrascritte al successivo aggiornamento: si cambia nel repo.

### 6. Secondo fattore (MFA)

Provare con un utente di test, senza gruppi e con una password provvisoria.

1. Al primo accesso deve essere obbligatorio configurare un'app di autenticazione (TOTP)
   oppure una passkey o chiave di sicurezza.
2. Uscire e rientrare: viene chiesto il secondo fattore. Con la passkey si entra senza
   password, anche dal pulsante "Accedi con una passkey".
3. Dalle impostazioni (<https://auth.agescicampania.net/if/user/#/settings>) generare i codici
   di recupero e usarne uno per entrare.
4. Provare "Password dimenticata?": arriva l'email e il link chiede **prima il secondo fattore**,
   poi la nuova password. Chi controlla solo la casella email non entra e non cambia la password.
5. Eliminare l'utente di test.

### 7. Altre funzioni

- Accesso con Google e Apple, con la MFA di Sestante: [MFA-GOOGLE-APPLE.md](MFA-GOOGLE-APPLE.md). I pulsanti restano nascosti
  finché mancano le credenziali.
- Informativa sulla privacy e termini di servizio: `resources/privacy.html` e
  `resources/termini.html`, con i link in fondo alla pagina di accesso. I link li imposta
  `imposta_link_legali` (`scripts/_sestante.sh`) a ogni installazione e aggiornamento.
- Elenco delle piattaforme dopo l'accesso: `resources/piattaforme.html`, mostrato su `/` a chi ha la
  sessione da una regola nel Caddy del frontend. Testi e icone vengono dai blueprint `provider-*.yaml`.
- Inviti creati dalle piattaforme: [INVITI-PIATTAFORME.md](INVITI-PIATTAFORME.md).
- Collegamento di una piattaforma: [INTEGRAZIONE-SSO.md](INTEGRAZIONE-SSO.md). I provider di
  Plancia, Tana e Timone sono già creati dai blueprint. Client ID e secret si prendono quando si
  installa la piattaforma, da <https://auth.agescicampania.net/if/admin/#/core/providers>. Si
  mettono solo nel `.env` della piattaforma, mai in chat, email o repo.
- Pagina «Account e piattaforme» di Timone: usa un secondo provider, «Timone AGESCI Campania - account». Client
  ID e secret vanno in `/opt/timone/.env` come `SESTANTE_ACCOUNT_CLIENT_ID` e
  `SESTANTE_ACCOUNT_CLIENT_SECRET`, poi `docker compose up -d` in `/opt/timone`.

### 8. Prova di riavvio [admin]

```bash
sudo reboot
# dopo un paio di minuti, di nuovo sul server:
systemctl status agesci-campania-web-frontend sestante      # "active (exited)" è corretto
sudo -iu agesci bash -c 'cd /opt/sestante && docker compose ps'   # tutti healthy
curl -I https://auth.agescicampania.net                     # 302
```

## Aggiornamento

Le modifiche (blueprint, script, versione di Authentik) si fanno nel repo: commit e push.
Ogni commit su `main` arriva in produzione al successivo aggiornamento, quindi va trattato come
un rilascio. Poi sul server:

```bash
ssh <admin>@<server>
sudo -iu agesci
cd /opt/sestante && scripts/aggiorna.sh
```

Non lanciarlo con `sudo` o da root. Lo script:

1. si ferma se ci sono modifiche locali a file di git;
2. scarica il repo con `git pull --ff-only`;
3. si ferma se in `.env.template` ci sono variabili che mancano in `.env`: aggiungerle e
   rilanciare;
4. salva il database in `backups/` (conserva gli ultimi 10 di questi salvataggi);
5. allinea `AUTHENTIK_TAG` in `.env` alla versione di `docker-compose.yml`;
6. scarica le immagini, riavvia, riapplica i blueprint, avatar e permessi;
7. controlla le unit systemd. Se sono cambiate, stampa i comandi per `<admin>`.

### Salire di versione di Authentik

Leggere prima le note di rilascio su <https://docs.goauthentik.io/releases/>.
**Authentik non supporta il downgrade.**

Sul proprio computer, nel repo:

1. Riscaricare il compose ufficiale, senza modificarlo a mano:

   ```bash
   curl -fsSL -o docker-compose.yml https://goauthentik.io/docker-compose.yml
   git diff docker-compose.yml          # controllare cosa cambia
   ```

2. Mettere la stessa versione in `AUTHENTIK_TAG` di `.env.template`. Le personalizzazioni
   restano in `docker-compose.override.yml`.
3. Commit e push.

Poi sul server eseguire `scripts/aggiorna.sh`, ripetere le [verifiche](#verifiche) e provare un
login. Se qualcosa non va, guardare `docker compose logs server worker`. Il ritorno alla
versione precedente richiede il ripristino del database: [BACKUP.md](BACKUP.md).

## Problemi comuni

| Sintomo | Causa probabile o controllo |
|---|---|
| Lo script dice che l'utente non può usare Docker | lanciarlo come `agesci` |
| "Rete agesci-proxy mancante" | installare prima il frontend |
| "Ci sono modifiche locali non committate" | `git status`: il server deve rispecchiare git |
| "dubious ownership" di git | comando lanciato da root o con `sudo` |
| "Variabili nuove in .env.template" | aggiungerle a `.env` e rilanciare |
| `502` da `https://auth.agescicampania.net` | `docker network inspect agesci-proxy` deve elencare il container `server` |
| Redirect `http://`, rotellina infinita, mixed content | header del proxy non accettati: `AUTHENTIK_LISTEN__TRUSTED_PROXY_CIDRS` (vedi `.env.template`) |
| Certificato non emesso | DNS, porte 80 e 443 nei firewall, log di Caddy |
| Caricamento di file dall'interfaccia fallito | permessi di `data/` |
| Servizi non `healthy` | `docker compose logs server worker`; il primo avvio richiede qualche minuto |
| `sestante.service` in errore dopo il boot | `journalctl -u sestante -b`, poi `sudo systemctl restart sestante` |
| Blueprint non applicati | leggere l'errore stampato, poi rilanciare lo script |
| Email non inviate | sezione email di `.env`, poi `docker compose up -d` |

Backup, copia cifrata su Google Drive (`BACKUP_DRIVE_ID` e `BACKUP_CHIAVE_PUBBLICA` in `.env`) e
ripristino: [BACKUP.md](BACKUP.md).
