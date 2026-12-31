# TODO — Sestante

Lavori aperti. Ogni sezione è indipendente, salvo i prerequisiti segnalati. Le cose fatte si
tolgono: la storia è nei commit, le decisioni in `Sestante_Progettazione.md` § 10, lo stato delle
fasi in `CLAUDE.md`.

---

## 1. Da completare sul server

- [ ] Verificare il backup notturno e attivare la copia cifrata su Google Drive, poi fare la prova di ripristino ([`docs/BACKUP.md`](docs/BACKUP.md))
- [ ] Fare almeno una prova di ripristino (stessa guida, in fondo)
- [ ] Verificare il gruppo `gestione-utenti` con una persona della segreteria
      ([`docs/GESTIONE-UTENTI.md`](docs/GESTIONE-UTENTI.md))
- [ ] Quando Tana esce dalla versione di prova: aggiornare il registro in
      [`docs/INTEGRAZIONE-SSO.md`](docs/INTEGRAZIONE-SSO.md) § 9, `README.md` e la tabella delle fasi

---

## 2. Flusso di Auto-Registrazione (Enrollment)

**Obiettivo**: Permettere agli utenti di crearsi un account su Sestante autonomamente,
senza intervento dell'amministratore.

### Decisione preliminare

Gli inviti creati dalle piattaforme (D-15) e dagli amministratori (D-24) ci sono già
(`docs/INVITI-PIATTAFORME.md`): qui si tratta solo della registrazione senza invito.

Prima di implementare, scegliere la modalità:

- **Registrazione libera** — chiunque raggiunga la pagina di login può creare un account.
  Adatto se Sestante è aperto a tutti gli utenti AGESCI Campania.
- **Solo su invito** — l'admin crea un link di invito monouso; solo chi riceve il link può
  registrarsi. Adatto per controllo stretto sugli accessi iniziali.

### Task

- [ ] Creare `blueprints/flow-enrollment.yaml` con la seguente pipeline di stages:
  1. `PromptStage` — chiede username, email, nome completo, password (+ conferma)
  2. `UserWriteStage` — crea l'utente in Authentik
  3. (opzionale) `EmailStage` — invia email di verifica prima del primo accesso
  4. `LoginStage` — accesso automatico al termine della registrazione
- [ ] Collegare l'enrollment flow all'`IdentificationStage` del flow di autenticazione
  principale (campo `enrollment_flow`) → comparirà il link "Crea account" nella pagina
  di login di Sestante
- [ ] Verificare che l'MFA (`flow-authn-mfa.yaml`) scatti correttamente al primo accesso
  post-registrazione (fase di configurazione TOTP/WebAuthn)

### Note tecniche

- Il `UserWriteStage` deve avere `create_users_as_inactive: false` per attivazione
  immediata (o `true` se si vuole moderazione admin)
- Per la modalità su invito usare il modello `authentik_stages_invitation.invitation` nei
  Blueprint e aggiungere un `InvitationStage` prima del `PromptStage`

---

## 3. Importazione Utenti da Plancia

> Da verificare prima di iniziare: serve ancora? Plancia è già collegata a Sestante dalla 3.0.0 e la
> query qui sotto è stata scritta per la versione precedente (la tabella ora potrebbe essere
> `accounts_user`).

**Obiettivo**: Migrare gli utenti esistenti di Plancia su Sestante, conservando le
password originali senza reset forzato.

### Perché funziona senza reset password

Django (e quindi Plancia) usa PBKDF2-SHA256 come algoritmo di hashing predefinito.
Authentik supporta nativamente gli stessi hash Django — nessuna conversione necessaria.

### Prerequisiti

- Accesso in lettura al database PostgreSQL di Plancia
- Python 3 con libreria `pyyaml` per lo script di conversione

### Task

- [ ] Esportare gli utenti attivi da Plancia con:

  ```sql
  COPY (
    SELECT username, email,
           COALESCE(first_name || ' ' || last_name, username) AS full_name,
           password
    FROM auth_user
    WHERE is_active = TRUE
    ORDER BY date_joined
  ) TO '/tmp/plancia_users.csv' CSV HEADER;
  ```

- [ ] Convertire il CSV con `scripts/plancia_to_blueprint.py` (già pronto):

  `python3 scripts/plancia_to_blueprint.py /tmp/plancia_users.csv > /tmp/users-import-plancia.yaml`

- [ ] Applicare il blueprint via UI Authentik:
  **System → Blueprints → Import** (o via API: `POST /api/v3/managed/blueprints/`)
- [ ] Verificare che almeno 3-5 utenti campione riescano ad accedere con la password originale

### Note

- Il Blueprint è idempotente (`state: present`): può essere ri-applicato senza duplicati
- Il file generato contiene hash delle password — **non versionarlo in git**
- Gli utenti importati non avranno MFA configurato; al primo login SSO verranno guidati
  a configurarlo (grazie a `flow-authn-mfa.yaml` già presente)

---

## 4. Sincronizzazione Automatica Nuovi Utenti Plancia → Sestante

> Da verificare prima di iniziare: serve ancora, ora che gli utenti entrano in Plancia via SSO?
> Le opzioni qui sotto sono state scritte per la versione precedente di Plancia.

**Obiettivo**: Quando un admin crea un utente direttamente in Plancia (non via SSO),
farlo comparire automaticamente anche su Sestante senza intervento manuale.

### Prerequisito comune (entrambe le opzioni)

- [ ] Creare `blueprints/service-account-plancia.yaml` — Service Account Authentik per
  Plancia con token API statico:

  ```yaml
  version: 1
  metadata:
    name: Service Account — Plancia
  entries:
    - model: authentik_core.user
      state: present
      identifiers:
        username: sa-plancia
      attrs:
        name: "Service Account Plancia"
        type: service_account
    - model: authentik_core.token
      state: present
      identifiers:
        identifier: sa-plancia-api-token
      attrs:
        user: !KeyOf sa-plancia
        intent: api
        description: "Token API per sincronizzazione utenti Plancia→Sestante"
  ```

  Dopo l'applicazione, recuperare il token generato da **Directory → Tokens** e
  salvarlo come `SESTANTE_SERVICE_TOKEN` nelle variabili d'ambiente di Plancia.

---

### Opzione A — Signal Django in Plancia (real-time, consigliata)

Richiede una modifica al codice di Plancia. Passare al team Plancia le seguenti
istruzioni da implementare:

**File da creare in Plancia**: `accounts/sestante_sync.py`

```python
"""Sincronizzazione real-time utenti Plancia → Sestante (Authentik)."""
import logging
import requests
from django.conf import settings
from django.contrib.auth import get_user_model
from django.db.models.signals import post_save
from django.dispatch import receiver

logger = logging.getLogger(__name__)
User = get_user_model()

SESTANTE_API = getattr(settings, "SESTANTE_API_URL", "https://auth.agescicampania.net")
SESTANTE_TOKEN = getattr(settings, "SESTANTE_SERVICE_TOKEN", "")


@receiver(post_save, sender=User)
def sync_new_user_to_sestante(sender, instance, created, **kwargs):
    if not created or not SESTANTE_TOKEN:
        return
    try:
        resp = requests.post(
            f"{SESTANTE_API}/api/v3/core/users/",
            headers={"Authorization": f"Bearer {SESTANTE_TOKEN}"},
            json={
                "username": instance.username,
                "email": instance.email,
                "name": instance.get_full_name() or instance.username,
                "type": "internal",
                "is_active": instance.is_active,
            },
            timeout=5,
        )
        if resp.status_code == 201:
            logger.info("Utente %s creato su Sestante.", instance.username)
        elif resp.status_code == 400 and "username" in resp.text:
            logger.debug("Utente %s già esistente su Sestante.", instance.username)
        else:
            logger.warning("Sestante sync: HTTP %s per %s", resp.status_code, instance.username)
    except requests.RequestException as exc:
        logger.error("Impossibile sincronizzare %s su Sestante: %s", instance.username, exc)
```

**Da fare in Plancia**:
- Importare `sestante_sync` in `AppConfig.ready()` dell'app `accounts`
- Aggiungere a `.env.prod`:
  ```
  SESTANTE_API_URL=https://auth.agescicampania.net
  SESTANTE_SERVICE_TOKEN=<token dal blueprint sa-plancia>
  ```

---

### Opzione B — Script di sync batch (nessuna modifica a Plancia)

- [ ] Creare `scripts/sync_plancia_to_sestante.py` — confronta utenti Plancia vs Authentik
  e crea quelli mancanti tramite API; eseguire via cron o GitHub Actions giornalmente

```python
#!/usr/bin/env python3
"""Sync batch: crea su Sestante gli utenti Plancia che non esistono ancora."""
import os, csv, subprocess, json, requests

SESTANTE = os.environ["SESTANTE_API_URL"]
TOKEN = os.environ["SESTANTE_SERVICE_TOKEN"]
PLANCIA_DB_URL = os.environ["PLANCIA_DATABASE_URL"]

headers = {"Authorization": f"Bearer {TOKEN}"}

# Recupera utenti esistenti su Sestante
existing = {u["username"] for u in requests.get(
    f"{SESTANTE}/api/v3/core/users/?page_size=10000", headers=headers
).json()["results"]}

# Legge utenti da Plancia (richiede accesso DB)
# Adattare in base all'ambiente di deploy (psql, pg_dump, etc.)
result = subprocess.run(
    ["psql", PLANCIA_DB_URL, "-c",
     "COPY (SELECT username,email,first_name,last_name FROM auth_user WHERE is_active) TO STDOUT CSV HEADER"],
    capture_output=True, text=True, check=True
)
for row in csv.DictReader(result.stdout.splitlines()):
    if row["username"] in existing:
        continue
    resp = requests.post(f"{SESTANTE}/api/v3/core/users/", headers=headers, json={
        "username": row["username"],
        "email": row["email"],
        "name": f"{row['first_name']} {row['last_name']}".strip() or row["username"],
        "type": "internal",
    })
    print(f"{'OK' if resp.status_code == 201 else 'ERR'} {row['username']}")
```

---

### Opzione C — SCIM (futuro, quando Plancia sarà aggiornata)

Authentik espone un SCIM Provider che può ricevere eventi di provisioning standard.
Quando Plancia sarà pronta, configurare il SCIM endpoint e registrarlo in Plancia come
SCIM client per una sincronizzazione bidirezionale automatica senza codice custom.

---

## 5. Login Social (Apple / Google / Microsoft)

**Obiettivo**: Permettere agli utenti di accedere a Sestante con i propri account
Google, Microsoft o Apple, senza creare una password separata.

Google e Apple sono attivi in produzione dal 2026-12-31 (procedura in
[`docs/MFA-GOOGLE-APPLE.md`](docs/MFA-GOOGLE-APPLE.md)). Resta da fare:

- [ ] Completare le verifiche del § 3 della guida: utente senza secondo fattore, account sconosciuto

Le redirect URI per tutti i provider seguono il pattern:
`https://auth.agescicampania.net/source/oauth/callback/<slug>/`

---

### 5a. Microsoft (Entra ID / Azure AD)

**Prerequisiti** — completare su [portal.azure.com](https://portal.azure.com) → Entra ID → App registrations:

- [ ] **New registration**:
  - Name: "Sestante SSO"
  - Supported account types: "Accounts in any organizational directory and personal Microsoft accounts"
    (o "single tenant" se solo account aziendali AGESCI)
  - Redirect URI: `https://auth.agescicampania.net/source/oauth/callback/entra-id/`
- [ ] Annotare **Application (client) ID** e **Directory (tenant) ID**
- [ ] In **Certificates & Secrets** → New client secret → copiare subito il valore
  (mostrato una sola volta)
- [ ] In **API permissions** aggiungere (Delegated): `email`, `profile`, `openid`, `User.Read`
- [ ] Aggiungere a `.env`:
  ```
  SOCIAL_MICROSOFT_CLIENT_ID=...
  SOCIAL_MICROSOFT_CLIENT_SECRET=...
  SOCIAL_MICROSOFT_TENANT_ID=...   # o "common" per multi-tenant
  ```

**Task Authentik**:

- [ ] Creare `blueprints/source-microsoft.yaml`:

  ```yaml
  version: 1
  metadata:
    name: Source — Microsoft Entra ID
  entries:
    - model: authentik_sources_oauth.oauthsource
      state: present
      identifiers:
        slug: entra-id
      attrs:
        name: "Microsoft"
        provider_type: azure-ad
        consumer_key: !Env SOCIAL_MICROSOFT_CLIENT_ID
        consumer_secret: !Env SOCIAL_MICROSOFT_CLIENT_SECRET
        # Per single-tenant sostituire "common" con il tenant ID
        oidc_well_known_url: "https://login.microsoftonline.com/!Env SOCIAL_MICROSOFT_TENANT_ID/v2.0/.well-known/openid-configuration"
        enabled: true
        authentication_flow: !Find [authentik_flows.flow, [slug, sestante-accesso-social]]
        enrollment_flow: null
  ```

  > Nota: `!Env` dentro una stringa non viene sostituito: comporre l'URL con
  > `!Format ["https://login.microsoftonline.com/%s/v2.0/.well-known/openid-configuration", !Env SOCIAL_MICROSOFT_TENANT_ID]`.
  > Seguire lo schema di `source-google.yaml` (sorgente spenta senza credenziali, `email_link`,
  > nessun enrollment) e aggiungere la sorgente a
  > `sources` dello stage di identificazione in `flow-authn-mfa.yaml`.

---

## 6. Rendere più gradevole l'elenco delle piattaforme (`/if/user/`)

Dopo l'accesso si arriva all'«Application Dashboard» di serie di Authentik. Senza fretta, mostrare
prima all'utente una proposta. Problemi visti il 2026-12-31:

- [ ] Testi in inglese («Application Dashboard», «Search for an application by name…»)
- [ ] Nomi delle piattaforme tagliati nei riquadri; nessuna descrizione (`meta_description` è vuota)
- [ ] Colori di serie (blu, sfondo grigio in diagonale) invece di quelli della home e dell'accesso
- [ ] Ricerca, notifiche e menu dei riquadri: valutare se servono, con così poche piattaforme
- [ ] Icona di Tana con una riga verticale a sinistra: controllare il file, che sta nel repo di Tana

Strade da valutare: impostazioni e CSS del brand (`blueprints/brand.yaml`), da ricontrollare a ogni
versione di Authentik, oppure una pagina propria nello stile di `resources/home.html`.

Proposta pronta il 2026-12-31 (pagina propria, da approvare).

---

## 7. Passare ad Authentik 2026.11

Aspettare qualche versione correttiva, poi provarla in locale. Da adattare prima:

- [ ] `scripts/_sestante.sh`: `imposta_avatar` e `imposta_link_legali` usano il modello `Tenant`, toccato
  dalla rimozione della multi-tenancy: verificare dove sono ora le impostazioni
- [ ] `blueprints/scope-avatar.yaml`: le mappature devono restituire un dizionario o `None`
- [ ] Link con `/#/` in avvisi e documenti: vengono reindirizzati, ma vanno aggiornati
- [ ] `scripts/screenshot-guida/prepara_utente.py`: `set_password` non esiste più sull'utente
- [ ] Ricontrollare CSS del brand, traduzioni e flow (accesso, recupero, inviti, Google/Apple)
