# Gestione utenti da parte della segreteria regionale

La segreteria regionale crea gli utenti di Sestante e assegna loro i **ruoli globali** delle
piattaforme, senza poter toccare gli amministratori né darsi permessi maggiori. Configurazione
in [`blueprints/rbac-gestione-utenti.yaml`](../blueprints/rbac-gestione-utenti.yaml) e
[`scripts/permessi_gestione_utenti.py`](../scripts/permessi_gestione_utenti.py).

Il gruppo `gestione-utenti` (chi gestisce gli utenti in Sestante) è distinto dal ruolo globale
`segreteria` (ciò che una persona è sulle piattaforme): una persona può avere l'uno, l'altro o
entrambi.

## Cosa può fare un membro di `gestione-utenti`

| Azione | Su chi |
|---|---|
| Entrare nell'amministrazione di Sestante, vedere utenti e gruppi | tutti |
| Creare utenti | — |
| Modificare, disattivare, reimpostare la password / inviare il link di recupero | utenti **non** amministratori |
| Aggiungere o togliere persone dai ruoli globali | solo `admin-multipiattaforma` e `segreteria`, non `tecnici` |

Non può: modificare amministratori, membri di `gestione-utenti` (sé stesso compreso), account
di servizio o chiunque abbia accesso all'amministrazione; assegnare ruoli RBAC; aggiungere
persone ad `authentik Admins`, a `gestione-utenti` o a `tecnici` dall'interfaccia; cambiare la
configurazione di Sestante.

## Come funziona

- Permessi globali del ruolo `gestione-utenti`: accesso all'amministrazione, vista e creazione
  utenti, vista gruppi.
- Link di recupero mandato via email (D-30): il ruolo vede il solo stage `default-recovery-email`, che
  manda il messaggio; gli altri stage email restano invisibili e nessuno è modificabile.
- Permessi sui singoli utenti (vista, modifica, reset password):
  - gli utenti creati dalla segreteria li ricevono subito (permessi iniziali);
  - per tutti gli altri utenti non amministratori — creati dagli amministratori, importati —
    li assegna `scripts/permessi_gestione_utenti.sh`, **ogni ora** (timer
    `sestante-permessi.timer`) e a ogni `scripts/aggiorna.sh`. Dopo un'importazione di
    utenti si può lanciarlo subito a mano;
  - lo stesso script li **toglie** a chi diventa amministratore o entra in `gestione-utenti`
    (finestra massima di un'ora: per una promozione urgente lanciarlo a mano).
- Ogni creazione, modifica o eliminazione di utenti e gruppi fatta da un membro di
  `gestione-utenti` genera una **notifica** (email e campanella) al gruppo `authentik Admins`, con il
  testo di `blueprints/avvisi.yaml`. Se riguarda una persona che è in qualche gruppo, l'avviso li elenca:
  «Ora è in: segreteria, tecnici.». Sono i gruppi di quando parte l'avviso, di solito pochi secondi dopo:
  chi entra ed esce subito da un gruppo può non comparire. L'avviso arriva anche quando crea o modifica un
  token o una password per app (D-31): riporta l'identificatore, mai la chiave. Chi gestisce gli utenti di
  solito non ne ha bisogno: se l'avviso arriva inatteso, chiedere alla persona e, nel dubbio, seguire
  [Operatore compromesso](#operatore-compromesso).

## Pagina «Account e piattaforme» di Timone

Chi è in `gestione-utenti` può consultare da Timone, in sola lettura, gli account, le piattaforme in cui ogni
persona può entrare e i suoi ruoli (D-32). Timone riceve da Sestante un token della persona collegata
([`blueprints/provider-timone-account.yaml`](../blueprints/provider-timone-account.yaml)):

- vale al massimo 15 minuti, non si rinnova e Timone lo revoca all'uscita;
- ha gli stessi poteri della persona, non solo la lettura: a limitarsi a leggere è Timone. Vale anche per gli
  amministratori di Sestante, se sono nel gruppo;
- chi non è in `gestione-utenti` non lo ottiene, nemmeno se è amministratore di Sestante;
- togliere la persona dal gruppo non annulla un token già dato, che resta valido fino alla scadenza;
  disattivare l'account lo elimina subito, e non torna valido alla riattivazione;
- non compare fra i token dell'utente e non genera l'avviso D-31; ogni richiesta resta nel registro degli
  eventi come autorizzazione di «Timone – Account e piattaforme».

Se Timone fosse compromesso, un amministratore cambia subito il client secret: in
<https://auth.agescicampania.net/if/admin/#/core/providers> modifica «Timone AGESCI Campania - account».
Così non si ottengono altri token; quelli già dati scadono entro 15 minuti.

## Limite noto di Authentik (2026.8)

Chi può creare o modificare un utente può, usando direttamente le API, inserirlo in
**qualunque gruppo non superuser**: il controllo di Authentik blocca solo i gruppi che danno lo
stato di superuser. Un membro di `gestione-utenti` non può quindi diventare amministratore, ma
potrebbe per esempio creare un nuovo membro di `gestione-utenti` o mettere un utente in un
gruppo non previsto. Contromisure: la notifica sopra (un abuso si vede subito), i gruppi di
default con ruoli ampi (`authentik Read-only`, `authentik Agent-Users`) rimossi, nessun
permesso della segreteria su chi ha accesso all'amministrazione.

**Regola per gli amministratori**: non creare gruppi con ruoli RBAC oltre a quelli previsti; se
servono, valutare prima l'effetto di questo limite.

## Operazioni per gli amministratori

- **Aggiungere una persona alla segreteria**: utente nominale (non condiviso) → gruppo
  `gestione-utenti`. Lo fa solo un amministratore. Al primo accesso configura la MFA.
- **Nuovo ruolo globale** (nuovo gruppo che le piattaforme leggono dal claim `groups`): in
  `blueprints/rbac-gestione-utenti.yaml` aggiungere il gruppo con le due voci `permissions`
  come per `segreteria`, poi commit, push e `scripts/aggiorna.sh`.
- **Gruppo `tecnici`** (pattuglia informatica, D-33): fa eccezione, lo assegna solo un amministratore, da
  <https://auth.agescicampania.net/if/admin/#/identity/groups> → `tecnici` → Utenti. Sta in
  `blueprints/groups-global.yaml`, senza voci `permissions` per la segreteria. Chi ne fa parte può avviare gli
  aggiornamenti delle piattaforme: metterci solo account nominali. Vale anche qui il
  [limite noto](#limite-noto-di-authentik-20268): l'avviso agli amministratori elenca i gruppi in cui la
  persona si trova, quindi se `tecnici` compare inatteso va controllato.
- **Utenti invitati da una piattaforma** (path `utenti/invitati`, attributo
  `piattaforme_consentite`): entrano solo nella piattaforma che li ha invitati. Per allargare
  l'accesso la segreteria toglie l'attributo (o aggiunge lo slug di un'altra piattaforma) e solo
  dopo assegna eventuali ruoli globali. Vedi [INVITI-PIATTAFORME.md](INVITI-PIATTAFORME.md).
- **Utente che non riesce ad accedere** (password dimenticata, telefono con l'app dei codici
  perso): mandargli [AIUTO-ACCESSO.md](AIUTO-ACCESSO.md). Il link di recupero via email cambia la
  password ma chiede comunque il secondo fattore (D-19). Serve un intervento in due casi, sempre
  dopo aver verificato l'identità per un altro canale (telefono, di persona; mai fidarsi della sola
  email o di un messaggio):
  - **ha perso ogni secondo fattore** (telefono, passkey e codici di recupero): un
    **amministratore** apre l'utente in Directory → Utenti, scheda **Credenziali / Tokens →
    Autenticatori MFA**, ed elimina i dispositivi persi. Al prossimo accesso Sestante gliene fa
    configurare uno nuovo. La segreteria non può farlo: il ruolo `gestione-utenti` non ha permessi
    sui dispositivi;
  - **non può più leggere la sua email**: la segreteria la corregge e gli manda il link di recupero.
- **Utente disattivato che chiede il recupero della password** (D-28): resta disattivato e non entra,
  anche se legge ancora la sua email. La pagina di richiesta è uguale per tutti e l'email arriva
  comunque; dopo il link compare «Non puoi reimpostare la password con questo link. Chiedine uno nuovo o
  rivolgiti alla segreteria regionale.». Vale anche per i link mandati dalla segreteria o da un
  amministratore e per chi viene disattivato a recupero già iniziato. Per farlo rientrare: prima
  **riattivare** l'utente, poi mandargli un link nuovo.
- **Email di un utente corretta** (D-29): i link di recupero creati prima non valgono più, compresi quelli
  mandati dalla segreteria; ne serve uno nuovo. Chi è già entrato resta dentro: per farlo uscire un
  amministratore ne elimina le sessioni.
- **Verifica a mano dei permessi**: [agesci] `cd /opt/sestante && scripts/permessi_gestione_utenti.sh`
  stampa quanti utenti sono gestibili dalla segreteria e quanti esclusi, e quanti invitati
  dalle piattaforme hanno gruppi o ruoli non previsti.
- **Stato del timer**: `systemctl list-timers sestante-permessi.timer`,
  `journalctl -u sestante-permessi -n 20`.

## Operatore compromesso

Da seguire se l'account di un membro di `gestione-utenti` potrebbe essere in mano ad altri. Lo fa un
amministratore, **in quest'ordine**: l'account si riattiva solo alla fine.

1. **Disattivarlo**: Directory → Utenti → la persona → Disattiva. Le sessioni su Sestante si chiudono e i
   token smettono di funzionare. Le sessioni già aperte sulle piattaforme si chiudono lì.
2. **Eliminare tutti i suoi token**: Directory → Token e password dell'app, cercare il nome utente,
   selezionare tutto ed eliminare; ripetere la ricerca e controllare che **non ne resti nessuno**. Non
   basta aspettare la scadenza: quelli non eliminati tornano validi alla riattivazione.
3. **Controllare che cosa ha fatto**: Eventi → Log, filtrando per il suo nome utente. In particolare:
   - persone create o modificate, e chi è finito in un gruppo: confrontare i membri di
     `gestione-utenti`, `admin-multipiattaforma`, `segreteria` e `tecnici` con quelli attesi;
   - password impostate: nel registro l'evento della password è a nome della **persona** a cui è stata
     cambiata; a nome dell'operatore, nello stesso momento, c'è la modifica di quell'utente;
   - email cambiate e link di recupero: cercare `password-reset` in Token e password dell'app ed eliminare
     quelli ancora presenti (chi ne aveva bisogno ne chiede un altro).

   Alle persone coinvolte si corregge l'email se serve, si cambia la password e si chiudono le sessioni.
4. **Cambiare la password** dell'operatore dalla sua scheda (il link di recupero non funziona su un account
   disattivato, D-28) e **verificare il secondo fattore** con la persona, al telefono o di persona:
   eliminare i dispositivi che non riconosce.
5. **Solo dopo, riattivarlo**, e comunicargli la password per un canale sicuro; al primo accesso la cambia.
