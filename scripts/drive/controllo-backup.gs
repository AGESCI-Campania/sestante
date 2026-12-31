/**
 * Controllo quotidiano delle copie di backup nel Drive condiviso (docs/BACKUP.md).
 * Google Apps Script: gira su Google con l'account di un Gestore del Drive, non sul server.
 *
 * Ogni mattina:
 * 1. blocca le copie nuove: il service account del server può modificare i file, ma non quelli
 *    bloccati; li sblocca solo un Gestore;
 * 2. mette nel cestino le copie più vecchie di GIORNI (Google le elimina dopo altri 30 giorni),
 *    tenendo sempre almeno le ultime MINIMO;
 * 3. manda un'email se manca una copia recente o se qualcosa va storto.
 *
 * Il progetto va tenuto nel Drive PERSONALE del Gestore, mai nel Drive condiviso dei backup: lì il
 * service account potrebbe modificarlo. Serve il servizio avanzato "Drive API" v3.
 */
const DRIVE_ID = 'INCOLLARE-ID-DEL-DRIVE';
const AVVISI_A = 'INCOLLARE-EMAIL';
const GIORNI = 90;
const MINIMO = 14;
const ORE_MASSIME = 26;
// Gli archivi fino al 2026-12-30 hanno nel nome anche la versione di Authentik
const NOME = /^sestante-\d{8}-\d{6}(-\d+(\.\d+)+)?\.tar\.gz\.age$/;

function controllaBackup() {
  const problemi = [];
  const prova = (cosa, azione) => {
    try { return azione(); } catch (e) { problemi.push(cosa + ': ' + e.message); }
  };

  const copie = prova('Lettura del Drive', elencaCopie_);
  if (copie) {
    const ore = copie.length ? (Date.now() - new Date(copie[0].createdTime)) / 36e5 : Infinity;
    if (ore > ORE_MASSIME) {
      problemi.push(copie.length
        ? 'Nessuna copia nuova: l\'ultima è ' + copie[0].name + ', di ' + Math.floor(ore) + ' ore fa.'
        : 'Nel Drive non c\'è nessuna copia.');
    }
    copie.filter((f) => !bloccata_(f)).forEach((f) => prova('Blocco di ' + f.name, () => blocca_(f, true)));
    const limite = Date.now() - GIORNI * 864e5;
    copie.slice(MINIMO).filter((f) => new Date(f.createdTime) < limite)
      .forEach((f) => prova('Pulizia di ' + f.name, () => cestina_(f)));
  }

  console.log('Copie: ' + (copie ? copie.length : '?') + ', problemi: ' + problemi.length);
  if (problemi.length) {
    MailApp.sendEmail(AVVISI_A, 'Backup di Sestante: serve un controllo',
      'Il controllo quotidiano dei backup ha trovato questi problemi:\n\n- ' + problemi.join('\n- ') +
      '\n\nCosa guardare sul server:\n' +
      '  systemctl status sestante-backup.service\n  journalctl -u sestante-backup -n 50\n\n' +
      'Istruzioni: https://github.com/AGESCI-Campania/sestante/blob/main/docs/BACKUP.md');
  }
}

/** Da eseguire una volta a mano: chiede i permessi, attiva il controllo quotidiano e lo prova. */
function installa() {
  ScriptApp.getProjectTriggers().forEach((t) => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger('controllaBackup').timeBased().everyDays(1).atHour(7).inTimezone('Europe/Rome').create();
  MailApp.sendEmail(AVVISI_A, 'Backup di Sestante: controllo attivato',
    'Il controllo quotidiano delle copie nel Drive condiviso è attivo. Se arriva questa email, arrivano anche gli avvisi.');
  controllaBackup();
}

/** Solo i file del backup, dal più recente. Ogni altro file nel Drive non viene mai toccato. */
function elencaCopie_() {
  const copie = [];
  let pagina;
  do {
    const r = Drive.Files.list({
      corpora: 'drive', driveId: DRIVE_ID, includeItemsFromAllDrives: true, supportsAllDrives: true,
      q: "trashed = false and name contains 'sestante-'", pageSize: 200, pageToken: pagina,
      fields: 'nextPageToken, files(id, name, createdTime, contentRestrictions(readOnly, ownerRestricted))',
    });
    copie.push(...(r.files || []).filter((f) => NOME.test(f.name)));
    pagina = r.nextPageToken;
  } while (pagina);
  return copie.sort((a, b) => new Date(b.createdTime) - new Date(a.createdTime));
}

function bloccata_(f) {
  return (f.contentRestrictions || []).some((c) => c.readOnly && c.ownerRestricted);
}

function blocca_(f, si) {
  const regola = si ? { readOnly: true, ownerRestricted: true, reason: 'Copia di backup' } : { readOnly: false };
  Drive.Files.update({ contentRestrictions: [regola] }, f.id, null, { supportsAllDrives: true });
}

function cestina_(f) {
  const cestina = () => Drive.Files.update({ trashed: true }, f.id, null, { supportsAllDrives: true });
  try {
    cestina();
  } catch (e) {
    blocca_(f, false);
    cestina();
  }
}
