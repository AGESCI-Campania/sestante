#!/usr/bin/env bash
# Copia cifrata dei backup su un Drive condiviso di Google. La lancia scripts/backup.sh, a archivio
# finito, se in .env c'è BACKUP_DRIVE_ID; si può lanciare anche a mano. Istruzioni: docs/BACKUP.md.
#
# - Cifratura con age e una chiave pubblica: la privata, che serve ad aprire le copie, NON sta sul
#   server.
# - Il service account è "Collaboratore" del Drive: aggiunge file, non li elimina. Blocco delle
#   copie, pulizia e avvisi li fa scripts/drive/controllo-backup.gs, con l'account di un Gestore.
# - Invia tutti gli archivi locali che su Drive mancano: se una notte l'invio fallisce, recupera
#   quella dopo.
#
# Uso:  scripts/invia_backup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_comune.sh

for comando in age rclone; do
	command -v "$comando" >/dev/null 2>&1 ||
		errore "Comando mancante: $comando. L'amministratore lo installa con: sudo apt install age rclone"
done
[[ -f .env ]] || errore ".env mancante: Sestante non è installato in $(pwd -P)."

drive="$(leggi_var BACKUP_DRIVE_ID)"
pubblica="$(leggi_var BACKUP_CHIAVE_PUBBLICA)"
account="${HOME:?}/.config/sestante-backup/service-account.json"
[[ "$drive" =~ ^[A-Za-z0-9_-]+$ ]] || errore "BACKUP_DRIVE_ID mancante o non valido in .env."
# Rifiuta anche la chiave privata incollata per errore (AGE-SECRET-KEY-…) e le chiavi post-quantum
# (age1pq1…), che age 1.2 di Ubuntu 26.04 non conosce
[[ "$pubblica" =~ ^age1[0-9a-z]{58}$ ]] ||
	errore "BACKUP_CHIAVE_PUBBLICA mancante o non valida in .env: deve iniziare con age1 ed essere lunga 62 caratteri (age-keygen -pq=false)."
[[ -r "$account" ]] || errore "Chiave del service account mancante o non leggibile: $account"
[[ "$(stat -c %a "$account")" =~ ^[46]00$ ]] || errore "Permessi troppo larghi: chmod 600 $account"

dest="$(leggi_var BACKUP_DIR)"; dest="${dest:-backups}"

# --config "": nessun file di configurazione, tutto è qui
su_drive() {
	rclone --config "" --drive-service-account-file "$account" --drive-team-drive "$drive" \
		--drive-scope drive --contimeout 30s --timeout 5m --retries 3 "$@"
}

umask 077
lavoro="$(mktemp -d)"
trap 'rm -rf "$lavoro"' EXIT

presenti="$(su_drive lsf --files-only :drive:)" || errore "Drive condiviso non raggiungibile."

# Solo gli ultimi 14 giorni, anche se BACKUP_GIORNI è più alto: le copie già tolte da Drive dalla
# pulizia non devono tornarci
inviati=0
while IFS= read -r archivio; do
	nome="$(basename "$archivio").age"
	grep -qxF "$nome" <<< "$presenti" && continue
	info "Cifro e invio $nome"
	age --encrypt --recipient "$pubblica" --output "$lavoro/$nome" "$archivio"
	# rclone confronta da sé la somma di controllo del file arrivato con quella del file inviato
	su_drive copyto "$lavoro/$nome" ":drive:$nome" || errore "Invio di $nome non riuscito."
	rm -f "$lavoro/$nome"
	inviati=$((inviati + 1))
done < <(find "$dest" -maxdepth 1 -name 'sestante-*.tar.gz' -mtime -14 | sort)

info "Copie inviate al Drive condiviso: $inviati."
