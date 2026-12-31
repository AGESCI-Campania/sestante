#!/usr/bin/env bash
# Backup completo di Sestante in un unico archivio: dump del database, .env (contiene
# AUTHENTIK_SECRET_KEY, senza la quale il dump non basta), data/, secrets/ e versione (tag di
# Authentik con cui ripristinare). Nome dell'archivio come da contratto del frontend, § 3.
# Eseguito ogni notte dal timer systemd sestante-backup.timer (vedi docs/BACKUP.md);
# si può lanciare anche a mano. Ripristino: docs/BACKUP.md.
#
# Uso:  scripts/backup.sh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/_comune.sh

richiedi_comandi docker tar gzip
[[ -f .env ]] || errore ".env mancante: Sestante non è installato in $(pwd -P)."

dest="$(leggi_var BACKUP_DIR)"; dest="${dest:-backups}"
giorni="$(leggi_var BACKUP_GIORNI)"; giorni="${giorni:-14}"
[[ "$giorni" =~ ^[0-9]+$ ]] || errore "BACKUP_GIORNI non valido: $giorni"

# Archivi leggibili dal gruppo della cartella (es. un utente dedicato a leggerli), non da altri
umask 027
mkdir -p "$dest"

versione="$(leggi_var AUTHENTIK_TAG)"
[[ -n "$versione" ]] || errore "AUTHENTIK_TAG vuota in .env."
nome="sestante-$(date +%Y%m%d-%H%M%S).tar.gz"
lavoro="$(mktemp -d)"
trap 'rm -rf "$lavoro"' EXIT

info "Dump del database."
docker compose exec -T postgresql sh -c 'pg_dump -U "$POSTGRES_USER" "$POSTGRES_DB"' > "$lavoro/database.sql"
[[ -s "$lavoro/database.sql" ]] || errore "Dump del database vuoto."
cp .env "$lavoro/env"
printf '%s\n' "$versione" > "$lavoro/versione"

info "Creo l'archivio $dest/$nome"
# Scritto con un nome nascosto e rinominato alla fine: chi sincronizza la cartella non vede
# mai un archivio a metà (escludere i file che iniziano con "." dalla sincronizzazione)
tar -czf "$dest/.$nome.parziale" -C "$lavoro" database.sql env versione -C "$(pwd -P)" data secrets
mv "$dest/.$nome.parziale" "$dest/$nome"

# Rotazione: solo gli archivi di questo script, non quelli di aggiorna.sh
find "$dest" -maxdepth 1 -name 'sestante-*.tar.gz' -mtime "+$giorni" -delete
find "$dest" -maxdepth 1 -name '.sestante-*.parziale' -mmin +120 -delete

info "Backup completato: $dest/$nome ($(du -h "$dest/$nome" | cut -f1))."

# Copia cifrata su Drive, se configurata (docs/BACKUP.md). Se fallisce, fallisce anche la unit
if [[ -n "$(leggi_var BACKUP_DRIVE_ID)" ]]; then
	scripts/invia_backup.sh
fi
