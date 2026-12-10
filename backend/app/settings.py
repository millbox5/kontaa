from __future__ import annotations

from pydantic_settings import BaseSettings


class Settings(BaseSettings):
    app_version: str = "0.1.0"
    environment: str = "development"

    uvicorn_host: str = "127.0.0.1"
    uvicorn_port: int = 8080
    uvicorn_reload: bool = False

    # MySQL storage. The defaults target a local server for development; point
    # these at the production database when it is ready.
    mysql_host: str = "127.0.0.1"
    mysql_port: int = 3306
    mysql_user: str = "root"
    mysql_password: str = "admin"
    mysql_database: str = "rssms"
    mysql_dsn: str = ""  # kept for backward compatibility; unused

    licence_secret: str = "kontaa-dev-licence-secret-change-me"

    # JSON registry of licences issued by the kontaa admin CLI. Relative paths
    # are resolved against the backend directory.
    licence_registry: str = "data/licences.json"

    # ------------------------------------------------- server-managed licences
    # The private Ed25519 key used to sign activation and heartbeat tokens.
    # Relative paths resolve against the backend directory. The matching public
    # key is bundled in the app as assets/keys/public.pem.
    licence_signing_key: str = "../tools/rssms-license/keys/private.pem"
    licence_signing_key_pem: str = ""  # inline alternative for managed hosts
    licence_signing_kid: str = "kontaa-1"

    # Six-digit activation codes are stored only as HMAC-SHA256 hashes. Change
    # this per deployment; rotating it invalidates outstanding unused codes.
    licence_code_pepper: str = "kontaa-dev-code-pepper-change-me"

    # Admin endpoints require this header (X-Admin-Token). Empty disables the
    # admin API entirely rather than leaving it open.
    licence_admin_token: str = ""
    admin_owner_email: str = "tuyishimireemmanuel24@gmail.com"
    admin_panel_url: str = "https://panel.kontaa.kaascan.com"

    # A heartbeat token is deliberately short-lived: the app can run offline
    # for the grace window, then must check in again.
    licence_token_ttl_seconds: int = 54 * 3600
    licence_heartbeat_interval_seconds: int = 6 * 3600
    licence_heartbeat_grace_seconds: int = 48 * 3600
    licence_clock_skew_seconds: int = 300

    # Brute-force guard for activation attempts.
    licence_activation_max_attempts: int = 10
    licence_activation_window_seconds: int = 900

    # Keep the old signed-key activation path available for existing schools.
    licence_legacy_keys_enabled: bool = True

    # Full-access mode: when on, every licence endpoint short-circuits to a
    # permissive, accepted response (a signed, far-future "lifetime" session)
    # before any PocketBase or licence-database logic runs. Licensing is being
    # retired, so the unified backend (which has no PocketBase) uses this to
    # give every school full access and never block the app.
    licence_full_access: bool = False

    # ------------------------------------------------- PocketBase activation
    # The app checks in against PocketBase through this service. Set the URL
    # and a superuser login (or a long-lived admin token). Leave these empty
    # to keep the legacy code path only; the new check-in endpoint then
    # answers 503 and the app falls back to its cached state.
    pb_url: str = ""
    pb_admin_email: str = ""
    pb_admin_password: str = ""
    pb_admin_token: str = ""
    pb_timeout_seconds: int = 15

    # Folder holding published application builds offered by /api/v1/app/*.
    # Relative paths are resolved against the backend directory.
    releases_dir: str = "releases"
    # Largest build the admin panel may upload.
    release_max_bytes: int = 600 * 1024 * 1024
    # Importing builds from a GitHub release: "owner/name", and a token with
    # read access to its releases when the repository is private.
    # The same repository and token dispatch the Play publish workflow, so the
    # token also needs "Actions: write" when the admin panel publishes to Play,
    # and "Secrets: write" when it saves Play credentials from the panel.
    github_releases_repo: str = ""
    github_token: str = ""
    # Workflow the panel asks GitHub to run, and the ref it runs from. The
    # default is the Play publish workflow on the main branch.
    github_play_workflow: str = "play.yml"
    github_play_ref: str = "main"
    # Google OAuth web client used to connect a Play Console account from the
    # panel. The redirect URI must match the Google Cloud OAuth client.
    google_play_oauth_client_id: str = ""
    google_play_oauth_client_secret: str = ""
    google_play_oauth_redirect_uri: str = ""
    google_play_oauth_return_url: str = ""
    google_play_oauth_state_secret: str = ""
    # Google Drive OAuth and authenticated encrypted system backups.
    google_drive_oauth_client_id: str = ""
    google_drive_oauth_client_secret: str = ""
    google_drive_oauth_redirect_uri: str = ""
    google_drive_oauth_return_url: str = ""
    google_drive_oauth_state_secret: str = ""
    google_drive_backup_encryption_key: str = ""
    # Persistent backend data and release volumes included in Drive backups.
    backup_data_dir: str = "data"



    # ------------------------------------------------------- cloud sign-in
    # Signs OTP hashes and session tokens. Give every deployment its own value.
    auth_secret: str = ""
    otp_ttl_seconds: int = 300
    otp_max_attempts: int = 5
    # Minimum gap between two codes sent to the same address, so the endpoint
    # cannot be used to flood an inbox.
    otp_resend_seconds: int = 45
    session_ttl_seconds: int = 30 * 24 * 3600

    # SMTP relay used to deliver sign-in and verification codes. Credentials
    # belong in `.env` (git-ignored), never in this file. When [smtp_host] or
    # [smtp_from] is empty the code is written to the server log instead.
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from: str = ""
    smtp_starttls: bool = True
    smtp_timeout_seconds: int = 15

    # ------------------------------------------------------------ payments
    # Licence price, per month, in Rwandan francs. Coupons take a percentage
    # off this.
    plan_monthly_price_rwf: int = 60000
    plan_code: str = "standard"
    plan_seats: int = 1
    plan_max_months: int = 12

    # InTouchPay mobile money gateway. Credentials belong in `.env`, never in
    # the app: anyone holding them can move money on the account.
    #   (empty) — live once the three INTOUCH_* credentials are set, else mock
    #   live    — real requests to InTouchPay
    #   mock    — nothing leaves the server; a test-only route approves payments
    payments_mode: str = ""
    intouch_base_url: str = "https://www.intouchpay.co.rw/api"
    intouch_username: str = ""
    intouch_account_no: str = ""
    intouch_partner_password: str = ""
    intouch_timeout_seconds: int = 70
    # Public https address of this API, used to build the callback URL that
    # InTouchPay posts the payment result to. Empty: the https address each
    # checkout request arrived on.
    public_base_url: str = ""
    # Optional basic-auth pair InTouchPay is configured to send on callbacks.
    intouch_callback_username: str = ""
    intouch_callback_password: str = ""
    # A payment with no answer after this long is shown as expired.
    payment_pending_ttl_seconds: int = 15 * 60

    # ------------------------------------------------------------ app content
    # The dashboard illustration and the announcements pushed to the app from
    # the admin panel. Relative paths are resolved against the backend
    # directory; point it at a volume.
    content_dir: str = "data/content"
    # Largest illustration the panel may upload.
    content_image_max_bytes: int = 8 * 1024 * 1024

    # ------------------------------------------------------------ IT rollout
    # Where the rollout CLI's links, runs, events and uploaded database
    # snapshots live (a small SQLite file plus a snapshots folder). Relative
    # paths are resolved against the backend directory; point it at a volume.
    fleet_dir: str = "data/fleet"
    # Largest gzip-compressed database a machine may upload in one request.
    fleet_snapshot_max_bytes: int = 256 * 1024 * 1024
    # Snapshots older than this many days are deleted when a new run starts.
    fleet_snapshot_keep_days: int = 30

    model_config = {
        "env_file": ".env",
        "env_file_encoding": "utf-8",
        "extra": "ignore",
    }


settings = Settings()
