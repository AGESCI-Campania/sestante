# Accesso con Google e Apple, con la MFA

Tutto quello che serve per usare Google e Apple su Sestante con il secondo fattore (MFA):

- [Come funziona](#come-funziona)
- **Per chi amministra Sestante**: [attivare Google](#1-attivare-google),
  [attivare Apple](#2-attivare-apple), [applicare e verificare](#3-applicare-e-verificare)
- **Per chi usa le piattaforme**: [verifica in due passaggi di Google](#4-verifica-in-due-passaggi-di-google),
  [autenticazione a due fattori di Apple](#5-autenticazione-a-due-fattori-di-apple),
  [primo accesso](#6-primo-accesso)
- [Problemi comuni](#problemi-comuni) e [disattivare](#disattivare)

## Come funziona

| Come si entra | Primo passaggio | Secondo passaggio |
|---|---|---|
| Email e password | password | codice dell'app, passkey o codice di recupero |
| Google o Apple | account Google o Apple | **lo stesso secondo fattore di Sestante** |
| Passkey | passkey (impronta, volto o PIN) | nessuno: la passkey vale per entrambi |

- **Google e Apple sostituiscono la password, non il secondo fattore** (decisione D-18). Apple usa
  sempre due fattori, Google solo se la persona li ha attivati. Google può dichiararlo solo alle
  app che ha verificato e non lo garantisce: per questo Sestante chiede sempre il suo.
- La MFA del proprio account Google o Apple (punti 4 e 5) protegge quell'account ed è consigliata a
  tutti, ma **non sostituisce** quella di Sestante.
- **Nessuna registrazione automatica**: entra solo chi ha già un account Sestante con la **stessa
  email** dell'account Google o Apple. Al primo accesso i due account si collegano. Gli account
  continuano a crearli gli amministratori, la segreteria ([GESTIONE-UTENTI.md](GESTIONE-UTENTI.md)) o
  gli inviti delle piattaforme.
- Il collegamento per email è sicuro perché Google e Apple verificano gli indirizzi: non copiare
  `email_link` su provider che non lo fanno.
- Ogni pulsante compare nella pagina di accesso solo quando ci sono le sue credenziali.

Configurazione: [`source-google.yaml`](../blueprints/source-google.yaml),
[`source-apple.yaml`](../blueprints/source-apple.yaml) e
[`flow-accesso-social.yaml`](../blueprints/flow-accesso-social.yaml), che chiede il secondo fattore.

---

## Per chi amministra Sestante

Google e Apple sono indipendenti: si può attivare anche uno solo dei due.

### 1. Attivare Google

Serve un account Google **dell'associazione**, non personale: chi lo gestisce deve poterlo passare ad
altri. Su [Google Cloud Console](https://console.cloud.google.com):

1. Creare un progetto, per esempio `Sestante`.
2. **Google Auth Platform → Branding**: nome dell'app «Piattaforme Regionali AGESCI Campania», email di
   assistenza, dominio autorizzato `agescicampania.net` e questi indirizzi:

   | Campo | Indirizzo |
   |---|---|
   | Application home page | `https://auth.agescicampania.net/` |
   | Application privacy policy link | `https://auth.agescicampania.net/static/dist/assets/agesci/privacy.html` |
   | Application Terms of Service link | `https://auth.agescicampania.net/static/dist/assets/agesci/termini.html` |

   Le due pagine sono in [`resources/`](../resources): se cambiano i dati trattati o i fornitori,
   aggiornarle insieme alla data.
3. **Google Auth Platform → Audience**: tipo **External**, poi **Publish app**, così lo stato diventa
   *In production*. Sestante chiede solo `openid`, `email` e `profile`, che non sono dati sensibili.
4. **Google Auth Platform → Clients → Create client**: tipo *Web application*, nome `Sestante`. In
   *Authorized redirect URIs* scrivere esattamente:

   ```
   https://auth.agescicampania.net/source/oauth/callback/google/
   ```

5. Copiare subito **Client ID** e **Client secret**: il secret si vede una volta sola. Se si perde, se
   ne crea un altro dallo stesso client.

Sul server, in `/opt/sestante/.env`, compilare queste righe togliendo il `#`. Se non ci sono (`.env`
creato prima che esistessero: `aggiorna.sh` non le aggiunge), scriverle in fondo al file. Niente
commenti sulla stessa riga:

```
SOCIAL_GOOGLE_CLIENT_ID=...apps.googleusercontent.com
SOCIAL_GOOGLE_CLIENT_SECRET=...
```

**Se l'associazione usa Google Workspace**, si può rendere obbligatoria la verifica in due passaggi per
i suoi account. Serve un super amministratore, nella
[Console di amministrazione](https://admin.google.com/ac/security/2sv): **Sicurezza → Autenticazione →
Verifica in due passaggi**. Prima si spunta «Consenti agli utenti di attivare la verifica in due
passaggi» e si avvisano le persone; quando l'hanno attivata tutte, si passa all'**Applicazione
forzata**. Non vale per gli account Gmail personali.

### 2. Attivare Apple

Serve un account **Apple Developer Program** dell'associazione (a pagamento), con ruolo *Account Holder*
o *Admin*. Su [developer.apple.com](https://developer.apple.com/account) → *Certificates, Identifiers &
Profiles*:

1. Annotare il **Team ID** (10 caratteri, nei dettagli dell'account).
2. **Identifiers → + → App IDs**: tipo *App*, descrizione `Sestante`, Bundle ID esplicito
   `net.agescicampania.sestante`, con **Sign in with Apple** attivo.
3. **Identifiers → + → Services IDs**: descrizione `Piattaforme Regionali AGESCI Campania` (è il nome che
   vedono gli utenti), identificativo `net.agescicampania.sestante.web`. Deve essere diverso da quello
   del punto 2.
4. Aprire il Services ID appena creato, attivare **Sign in with Apple** e scegliere **Configure**:
   - come App ID primario quello del punto 2;
   - in *Website URLs* il dominio `auth.agescicampania.net` e, come indirizzo di ritorno (*Return URL*):

     ```
     https://auth.agescicampania.net/source/oauth/callback/apple/
     ```

   Poi **Done → Continue → Save**.
5. **Keys → +**: nome `Sestante`, attivare **Sign in with Apple → Configure** con l'App ID del punto 2.
   Annotare il **Key ID** e scaricare il file `.p8`: si scarica **una volta sola**. Se si perde, si
   revoca la chiave e se ne crea una nuova.

Sul server, come utente `agesci`:

```bash
cd /opt/sestante
cp /percorso/AuthKey_XXXXXXXXXX.p8 secrets/apple-signin.p8   # file intero, righe BEGIN/END comprese
chmod 600 secrets/apple-signin.p8
```

e in `.env` compilare queste righe, come per Google (se mancano, scriverle in fondo al file):

```
SOCIAL_APPLE_SERVICES_ID=net.agescicampania.sestante.web
SOCIAL_APPLE_TEAM_ID=XXXXXXXXXX
SOCIAL_APPLE_KEY_ID=XXXXXXXXXX
```

Client secret e file `.p8` sono segreti: mai nel repo, in chat o per email.

### 3. Applicare e verificare

```bash
cd /opt/sestante
scripts/aggiorna.sh
```

Lo script ricrea i container con le nuove variabili e riapplica i blueprint. Se il blueprint non si
applica, l'errore indica di solito l'indirizzo di Google o Apple non raggiungibile.

Poi provare, in una finestra anonima:

1. nella pagina di accesso ci sono i pulsanti attivati;
2. un utente con la stessa email su Sestante e su Google (o Apple), **con** il secondo fattore: dopo
   Google o Apple, Sestante chiede il codice o la passkey, e solo dopo si entra;
3. un utente **senza** secondo fattore: dopo Google o Apple deve configurarlo prima di entrare;
4. un account Google o Apple sconosciuto a Sestante: accesso negato.

La MFA non va attivata a parte: arriva con i blueprint, anche per i pulsanti attivati in seguito.

---

## Per chi usa le piattaforme

### 4. Verifica in due passaggi di Google

Protegge il tuo account Google. Se è un account di lavoro o di scuola, può gestirla l'amministratore.

1. Apri [myaccount.google.com](https://myaccount.google.com) e vai su **Sicurezza e accesso**.
2. In «Come accedi a Google» scegli **Attiva la verifica in due passaggi** e segui le istruzioni.
3. Come secondo passaggio scegli, se puoi, una **passkey** o le **richieste di Google** sul telefono. I
   codici via SMS sono i meno sicuri.
4. Nella stessa sezione, **Verifica in due passaggi → Codici di backup**: scaricali o stampali. Sono 10,
   valgono una volta ciascuno e servono se perdi il telefono.

Istruzioni ufficiali: [verifica in due passaggi](https://support.google.com/accounts/answer/185839?hl=it),
[codici di backup](https://support.google.com/accounts/answer/1187538?hl=it).

### 5. Autenticazione a due fattori di Apple

È **obbligatoria** per usare «Accedi con Apple» e sulla maggior parte degli account è già attiva. Per
controllare o attivarla:

- **iPhone o iPad**: Impostazioni → *il tuo nome* → **Accesso e sicurezza** → **Autenticazione a due
  fattori**;
- **Mac**: Impostazioni di Sistema → *il tuo nome* → **Accesso e sicurezza** → **Autenticazione a due
  fattori**;
- **senza dispositivi Apple**: entra su [account.apple.com](https://account.apple.com) e segui la
  richiesta di aggiornare la sicurezza dell'account.

Tieni aggiornato il **numero di telefono autorizzato**: è lì che arrivano i codici se non hai con te un
dispositivo Apple.

Istruzioni ufficiali: [autenticazione a due fattori](https://support.apple.com/it-it/102660),
[Accedi con Apple](https://support.apple.com/it-it/102609).

### 6. Primo accesso

1. Nella pagina **Accedi** scegli **Google** o **Apple** ed entra con il tuo account. L'email deve essere
   la stessa del tuo account per le Piattaforme Regionali AGESCI Campania.
2. Ti viene chiesto anche il secondo fattore delle piattaforme. Se ne hai già uno, usalo e hai finito.
3. Se non ce l'hai, scegli come configurarlo:
   - **Passkey** (consigliata): confermi con impronta, volto o PIN. Si può salvare nel portachiavi di
     Apple o nel gestore delle password di Google;
   - **App di autenticazione**: inquadri il codice QR con Google Authenticator, Microsoft Authenticator o
     l'app Password di Apple, poi scrivi il codice di 6 cifre.
4. Appena entrato, apri **Il mio account → Credenziali → Iscrivi** e genera i **codici di recupero**:
   stampali o salvali lontano dal telefono. Senza, se perdi il telefono, può farti rientrare solo un
   amministratore.

Con una passkey, dalla volta dopo puoi usare **Accedi con una passkey** ed entrare in un solo passaggio,
senza Google, Apple o password.

Guida completa ai problemi di accesso: [AIUTO-ACCESSO.md](AIUTO-ACCESSO.md).

---

## Problemi comuni

| Problema | Soluzione |
|---|---|
| L'email dell'account Google o Apple è diversa da quella dell'account per le piattaforme | Entrare con la password, poi collegare l'account da **Il mio account → Servizi connessi**. Da lì si può anche scollegare |
| Con Apple si è scelto «Nascondi la mia email» | L'indirizzo `@privaterelay.appleid.com` non coincide: collegare l'account come sopra |
| «Source is not configured for enrollment» | Non esiste un account per le piattaforme con quell'email: va creato prima, o si usa l'altra email |
| Il pulsante non compare | Manca una variabile in `.env` (o il file `.p8`), oppure non è stato eseguito `scripts/aggiorna.sh` |
| Google risponde `redirect_uri_mismatch` | L'indirizzo di ritorno nel client non è identico a quello del punto 1, barra finale compresa |
| Telefono perso | [AIUTO-ACCESSO.md](AIUTO-ACCESSO.md), punto 1 |

## Disattivare

Commentare o svuotare le variabili del provider in `.env` ed eseguire `scripts/aggiorna.sh`: il pulsante
sparisce. I collegamenti degli utenti restano e tornano validi se lo si riattiva.

Se le credenziali sono compromesse, revocare subito il client secret su Google Cloud o la chiave su Apple
Developer, poi ripetere il punto 1 o 2 con quelle nuove.
