# Connecting Whoop and Wahoo

Client secrets, OAuth tokens, webhooks and redirect URIs.

## Secrets

The easy way: Settings → Connections → **Set up Whoop** (or Wahoo), paste the
app's client ID and secret, Save. Domestique writes them to
`OUTPOST_STORAGE_DIR/secrets/` (directory `700`, files `600`), applies them
without a restart, and never sends the secret back to the browser. Replace or
Remove from the same place; removing also disconnects. They travel with
backups of the storage directory, like the OAuth tokens.

Or name the files in the manifest, which takes precedence and locks the
Settings form. Client secrets are read only from files; the manifest is plaintext and its
`env` is visible in the process table, so a `DOMESTIQUE_*_CLIENT_SECRET` set
directly in the environment stops Domestique at start. On macOS, from the clipboard:

    mkdir -p ~/.config/domestique && chmod 700 ~/.config/domestique
    (umask 077; pbpaste > ~/.config/domestique/whoop-secret)   # copy the secret first
    (umask 077; pbpaste > ~/.config/domestique/wahoo-secret)

On Linux, write the files the same way with your editor or `cat > file`, then `chmod 600` them.

Each file must be non-empty and readable only by you (mode `600`); a
group- or world-readable file is refused, as ssh refuses a loose key. Client
IDs aren't secret and go in the manifest. OAuth access and refresh tokens are
kept in the SQLite database under `OUTPOST_STORAGE_DIR` (mode `600`), are never
returned by the API, MCP or exports, and are dropped by Settings → Disconnect.

## Webhooks (optional)

Polling always runs (Whoop every 30 minutes, Wahoo every 15). Webhooks bring
new data within seconds; for Whoop they also pass deletions on, which polling
can't. Settings → Connections → Webhooks shows what to enter for each.

- **Whoop**: in the developer dashboard add
  `<your Domestique address>/v1/webhooks/whoop`, model version **v2**.
  Requests must carry a valid `X-WHOOP-Signature` (HMAC-SHA256 of timestamp +
  body with the client secret, timestamp within 2 hours). Updates trigger a
  sync; a deleted workout, sleep or recovery is removed here too.
- **Wahoo**: in the developer portal turn webhooks on with
  `<your Domestique address>/v1/webhooks/wahoo` and the webhook token Settings
  shows (Domestique makes one on first run, kept in
  `OUTPOST_STORAGE_DIR/secrets/wahoo-webhook-token`; Settings can replace it).
  Wahoo signs nothing, so a matching token only triggers a Wahoo sync over the
  authenticated API; the FIT URL in the payload is never fetched.
- `outpost.toml` lists exactly those two paths in `public_paths`, so the
  gateway lets the providers' unauthenticated POSTs through; everything else
  under `/v1/` still needs a login. Bursts are batched into one sync after 10
  seconds and redeliveries are dropped.
- Both call from the public internet. A tailnet-only address (`*.ts.net`
  without Funnel) can't receive them; Outpost doesn't offer Funnel yet, so this
  needs the gateway reachable at a public hostname. Without that, leave the
  webhook URLs unset and polling carries on alone.

OAuth redirect URIs to register: `<your Domestique address>/v1/oauth/whoop/callback`
and `/v1/oauth/wahoo/callback`. Connect from Settings in the app.

