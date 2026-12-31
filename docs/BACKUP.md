# Backup e ripristino di Sestante

Sestante decide chi può entrare in **tutte** le piattaforme: perderne i dati significa
lasciare tutti fuori. Il backup va quindi tenuto **anche fuori dal server**.

## Cosa viene salvato

`scripts/backup.sh` crea un unico archivio `sestante-<AAAAMMGG-HHMMSS>.tar.gz` con:

| File nell'archivio | Contenuto |
|---|---|
| `database.sql` | dump PostgreSQL completo (utenti, gruppi, MFA, provider, sessioni…) |
| `env` | il `.env` del server: contiene `AUTHENTIK_SECRET_KEY` e `PG_PASS`. **Senza la chiave il dump non basta** (MFA, token e segreti cifrati non sarebbero più leggibili) |
| `data/` | file caricati dalla UI di Authentik |
| `secrets/` | file segreti letti dai blueprint (chiave Apple `apple-signin.p8`, vedi [MFA-GOOGLE-APPLE.md](MFA-GOOGLE-APPLE.md)) |
| `versione` | versione di Authentik (`AUTHENTIK_TAG`) con cui è stato fatto il backup |

Configurazione (blueprint, template, immagini, script) non serve: è in git.

L'archivio contiene segreti: va trattato come una password. La cartella sul server è
leggibile solo dal proprietario e dal gruppo della cartella; fuori dal server va
solo cifrato.

## Quando

- Ogni notte alle 03:30 (± 5 minuti) tramite il timer systemd `sestante-backup.timer`,
  installato da `scripts/installa.sh` / `scripts/aggiorna.sh` con la funzione
  `installa_backup_systemd` (`scripts/_sestante.sh`, che usa `installa_timer_systemd` di
  `scripts/_comune.sh`). Lo script gira come proprietario del
  repo (`agesci`); senza sudo, `installa.sh`/`aggiorna.sh` stampano il comando che
  l'amministratore deve eseguire. Se il server era spento all'ora prevista, il backup parte
  all'avvio successivo.
- A mano, quando serve: `scripts/backup.sh`.
- In più, `scripts/aggiorna.sh` salva sempre il database (`backups/authentik-*.sql.gz`,
  ultimi 10) prima di ogni aggiornamento.

Sul server gli archivi restano in `backups/` (in `.gitignore`) per 14 giorni. Cartella e
giorni si cambiano in `.env` con `BACKUP_DIR` e `BACKUP_GIORNI` (vedi `.env.template`).

Controlli [admin]:

```bash
systemctl list-timers sestante-backup.timer      # prossima e ultima esecuzione
systemctl status sestante-backup.service         # esito dell'ultima esecuzione
journalctl -u sestante-backup -n 50              # log
ls -lh /opt/sestante/backups/
```

## Copia cifrata su Google Drive

Ogni notte, finito il backup, `scripts/invia_backup.sh` cifra l'archivio e lo carica in un Drive
condiviso del Workspace di AGESCI Campania (D-26).

- **Cifratura** con [age](https://age-encryption.org). Sul server c'è solo la chiave pubblica, che
  chiude; la chiave privata, che apre, sta fuori dal server e dal Drive. **Se si perde la chiave
  privata, le copie non si aprono più.**
- **Il server non può eliminare le copie**: il service account è *Collaboratore* del Drive.
  Potrebbe però modificarle, quindi ogni mattina lo script di Google le blocca: da quel momento le
  sblocca solo un Gestore.
- **Se una notte l'invio fallisce**, quella dopo recupera gli archivi mancanti (ultimi 14 giorni).
- **Pulizia e avvisi** li fa `scripts/drive/controllo-backup.gs`, che gira su Google: cestina le copie
  dopo 90 giorni (Google le elimina dopo altri 30) tenendo sempre almeno le ultime 14, e manda
  un'email se manca la copia della notte. Avvisa quindi anche se il server è spento.

### 1. Drive condiviso e service account

1. Creare il Drive condiviso con almeno due *Gestori* dell'organizzazione e nessun gruppo. Nelle
   impostazioni lasciare attivo solo l'accesso di persone esterne all'organizzazione, perché Google
   considera esterno il service account. L'ID del Drive è la parte dell'indirizzo dopo `/folders/`.
2. Su Google Cloud abilitare *Google Drive API* e creare un service account solo per questo, senza
   ruoli e senza delega a livello di dominio. Aggiungerlo al Drive come **Collaboratore**.
3. Creare la sua chiave JSON. È un segreto: mai in git, per email o in chat.

### 2. Chiave di cifratura, sul proprio computer (mai sul server)

Su un Mac con [Homebrew](https://brew.sh):

```bash
brew install age
age-keygen -pq=false -o ~/Desktop/chiave-backup.txt
```

`-pq=false` è necessario: senza, le versioni recenti di `age` creano una chiave di tipo nuovo
(`age1pq1…`, lunghissima) che quella di Ubuntu 26.04 non sa usare.

Il comando stampa la chiave pubblica (`age1…`). Il file contiene la privata (`AGE-SECRET-KEY-1…`):
salvarne il contenuto in due posti sicuri, per esempio un gestore di password e una stampa in
busta chiusa, poi eliminare il file dal computer e svuotare il cestino.

### 3. Sul server

[admin]

```bash
sudo apt install age rclone
```

Dal proprio computer, copiare la chiave JSON nella home dell'amministratore (è leggibile solo da lui):

```bash
scp ~/Downloads/<file>.json <amministratore>@<server>:service-account.json
```

[admin] Consegnarla ad `agesci` e togliere la copia:

```bash
sudo install -d -o agesci -g agesci -m 700 /home/agesci/.config /home/agesci/.config/sestante-backup
sudo install -o agesci -g agesci -m 600 ~/service-account.json /home/agesci/.config/sestante-backup/
rm ~/service-account.json
```

Poi eliminare il file JSON anche dal proprio computer: se serve di nuovo, si crea una chiave nuova.
Per questo la chiave non è negli archivi.

[agesci] Aggiungere in `/opt/sestante/.env`, senza virgolette né commenti sulla stessa riga:

```bash
BACKUP_DRIVE_ID=<id-del-drive>
BACKUP_CHIAVE_PUBBLICA=age1…
```

e provare: `scripts/invia_backup.sh`. Il primo invio carica tutti gli archivi degli ultimi 14 giorni.
Da lì in poi ci pensa il timer del backup.

### 4. Controllo quotidiano su Google

Con l'account di un **Gestore** del Drive:

1. Aprire <https://script.google.com> → **Nuovo progetto**, nome `Controllo backup Sestante`. Il
   progetto resta nel Drive personale: **mai spostarlo nel Drive condiviso dei backup**, dove il
   service account potrebbe modificarlo.
2. **Impostazioni progetto**: fuso orario `Europe/Rome`.
3. **Editor → Servizi → +** → **Drive API**, versione `v3`, nome `Drive` → **Aggiungi**.
4. Sostituire il contenuto di `Codice.gs` con quello di
   [`scripts/drive/controllo-backup.gs`](../scripts/drive/controllo-backup.gs), compilare
   `DRIVE_ID` e `AVVISI_A` e salvare.
5. Scegliere la funzione `installa` → **Esegui** e accettare le autorizzazioni. Arriva un'email di
   conferma; nel Drive le copie risultano bloccate.

Il controllo gira ogni giorno fra le 7 e le 8. Le modifiche al file in questo repo vanno riportate
lì a mano. Se il Gestore lascia l'incarico, un altro deve rifare questi passi con il suo account.

### Aprire una copia

Un Gestore scarica il file `.age` dal Drive e, dove ha la chiave privata:

```bash
age --decrypt -i chiave-backup.txt -o sestante-AAAAMMGG-HHMMSS.tar.gz sestante-AAAAMMGG-HHMMSS.tar.gz.age
```

Si ottiene l'archivio descritto sopra, da usare nel ripristino. Contiene segreti in chiaro: eliminarlo
appena finito.

## Ripristino

### Su un server nuovo (o reinstallato)

1. Preparare il server e il frontend come per una prima installazione, creare
   `/opt/sestante` e clonare il repo, **senza** lanciare `scripts/installa.sh`.
2. [agesci] Se l'archivio arriva da Drive, prima decifrarlo (*Aprire una copia*). Estrarlo e rimettere `.env`, `data/` e `secrets/`:

   ```bash
   cd /opt/sestante
   mkdir -p /tmp/ripristino && tar -xzf /percorso/sestante-AAAAMMGG-HHMMSS.tar.gz -C /tmp/ripristino
   cp /tmp/ripristino/env .env && chmod 600 .env
   mkdir -p data && cp -a /tmp/ripristino/data/. data/
   mkdir -p secrets && chmod 700 secrets && cp -a /tmp/ripristino/secrets/. secrets/
   ```

   Gli archivi creati prima del 2026-11-17 non contengono `secrets/`: saltare l'ultima riga.

   Il file `versione` (e `AUTHENTIK_TAG` in `.env`) dice con quale Authentik è stato fatto il
   backup: va ripristinato con quella stessa versione, si aggiorna dopo. Gli archivi più vecchi
   non hanno il file: la loro versione è nel nome (`sestante-AAAAMMGG-HHMMSS-<versione>.tar.gz`).
3. Ricaricare il database **prima** di avviare Authentik (altrimenti crea un database vuoto
   con cui il dump va in conflitto):

   ```bash
   docker compose up -d postgresql
   docker compose ps postgresql          # attendere "healthy"
   docker compose exec -T postgresql sh -c 'psql -q -U "$POSTGRES_USER" "$POSTGRES_DB"' < /tmp/ripristino/database.sql
   ```

4. `scripts/installa.sh`: trova il `.env` esistente e non lo rigenera, avvia server e
   worker, riapplica i blueprint, installa unit systemd e timer di backup (eseguire i
   comandi per l'amministratore che stampa). Permessi di `data/` come nelle istruzioni di
   installazione.
5. Verifiche: login di un amministratore con la sua MFA, login SSO da una piattaforma.
6. `rm -rf /tmp/ripristino` (contiene segreti).

### Sullo stesso server (database danneggiato o da riportare indietro)

```bash
cd /opt/sestante
docker compose down
docker volume rm sestante_database          # cancella il database attuale!
```

poi dal punto 2 (`.env` e `data/` solo se vanno ripristinati anche loro).

### Prova di ripristino

Un backup mai ripristinato non è un backup verificato: fare la procedura almeno una volta
(es. su una macchina di prova con Docker, puntando l'host `auth.agescicampania.net` a quella
macchina solo localmente) e ripeterla dopo aggiornamenti importanti di Authentik.
