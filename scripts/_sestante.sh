# Funzioni specifiche di Sestante condivise da installa.sh e aggiorna.sh — non eseguire direttamente.
# shellcheck shell=bash

# Blueprint applicati esplicitamente, in quest'ordine (percorso relativo a /blueprints nel container).
# Authentik li scopre anche da solo, ma applicarli qui rende gli errori visibili subito.
BLUEPRINTS=(
	local/groups-global.yaml
	local/flow-recovery.yaml
	local/flow-cambio-password.yaml
	local/flow-accesso-social.yaml
	local/source-google.yaml
	local/source-apple.yaml
	local/flow-authn-mfa.yaml
	local/brand.yaml
	local/scope-avatar.yaml
	local/avvisi.yaml
	local/inviti-piattaforme.yaml
	local/provider-plancia.yaml
	local/provider-tana.yaml
	local/provider-timone.yaml
	local/traduzioni.yaml
	local/flow-avatar.yaml
	local/rbac-gestione-utenti.yaml
	local/provider-timone-account.yaml
)

# Applica i blueprint con qualche tentativo: al primo avvio i flow di default
# (referenziati con !Find) vengono creati in background dal worker e possono non esistere ancora.
# Tutti in un solo `ak apply_blueprint`, che li applica in ordine e si ferma al primo non valido:
# ogni comando `ak` avvia Django da capo (una decina di secondi), uno per blueprint era lento.
# Si riapplicano sempre tutti, anche quelli non cambiati: sono idempotenti e riportano a quanto
# scritto nel repo anche le modifiche fatte a mano in UI.
applica_blueprint() {
	local bp tentativo
	info "Applico ${#BLUEPRINTS[@]} blueprint."
	for tentativo in 1 2 3 4 5 6; do
		if docker compose exec -T worker ak apply_blueprint "${BLUEPRINTS[@]}" >/dev/null 2>&1; then
			for bp in "${BLUEPRINTS[@]}"; do
				info "Blueprint applicato: $bp"
			done
			return
		fi
		avviso "Blueprint non applicabili (tentativo $tentativo/6), riprovo tra 15s."
		sleep 15
	done
	docker compose exec -T worker ak apply_blueprint "${BLUEPRINTS[@]}" || true
	errore "Blueprint non applicati: vedere l'output sopra (quelli prima dell'errore sono applicati)."
}

# Impostazione Avatars di Authentik (Admin → System → Settings), che non si può esprimere come
# blueprint: prima l'immagine caricata dall'utente (blueprints/flow-avatar.yaml), poi
# l'emblema AGESCI Campania. Niente Gravatar: manderebbe dati degli utenti a un servizio esterno (D-20).
# `none` restituisce /static/dist/assets/images/user_default.png,
# sostituito da resources/avatar.png (docker-compose.override.yml). Non un URL esplicito: Authentik
# verificherebbe ogni URL con una richiesta HTTP dal container verso il proprio dominio pubblico.
# Riallineata a ogni installazione/aggiornamento.
AVATAR_MODI="attributes.avatar,none"

imposta_avatar() {
	local esito
	esito="$(docker compose exec -T worker ak shell -c "
from authentik.tenants.models import Tenant
Tenant.objects.filter(schema_name='public').update(avatars='$AVATAR_MODI')
print('Avatars:', Tenant.objects.get(schema_name='public').avatars)
" 2>/dev/null || true)"
	if grep -qx "Avatars: $AVATAR_MODI" <<<"$esito"; then
		info "Impostazione Avatars: $AVATAR_MODI"
	else
		avviso "Impostazione Avatars non applicata: impostarla a mano in Admin → System → Settings ($AVATAR_MODI)."
	fi
}

# Link in fondo alle pagine di accesso (impostazione "Footer links", anch'essa non esprimibile come
# blueprint): informativa e termini in resources/, pubblicati da Authentik. Gli stessi indirizzi sono
# dichiarati a Google (docs/MFA-GOOGLE-APPLE.md): non spostare i file.
imposta_link_legali() {
	local esito
	esito="$(docker compose exec -T worker ak shell -c "
from authentik.tenants.models import Tenant
base = '/static/dist/assets/agesci/'
Tenant.objects.filter(schema_name='public').update(footer_links=[
    {'name': 'Privacy', 'href': base + 'privacy.html'},
    {'name': 'Termini di servizio', 'href': base + 'termini.html'},
])
print('Link legali:', len(Tenant.objects.get(schema_name='public').footer_links))
" 2>/dev/null || true)"
	if grep -qx "Link legali: 2" <<<"$esito"; then
		info "Link a privacy e termini nella pagina di accesso."
	else
		avviso "Link a privacy e termini non applicati: impostarli in Admin → System → Settings (Footer links)."
	fi
}

# Backup notturno di database, .env, data/ e secrets/ (docs/BACKUP.md)
installa_backup_systemd() {
	installa_timer_systemd sestante-backup "backup di Sestante" "*-*-* 03:30" \
		scripts/backup.sh sestante.service
}

# Permessi della segreteria regionale sui singoli utenti, ogni ora (blueprints/rbac-gestione-utenti.yaml)
installa_permessi_systemd() {
	installa_timer_systemd sestante-permessi "permessi della segreteria su Sestante" hourly \
		scripts/permessi_gestione_utenti.sh sestante.service
}
