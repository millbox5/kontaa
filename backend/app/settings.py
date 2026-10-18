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

    # Folder holding published application builds offered by /api/v1/app/*.
    # Relative paths are resolved against the backend directory.
    releases_dir: str = "releases"

    # ------------------------------------------------------- cloud sign-in
    # Signs OTP hashes and session tokens. Give every deployment its own value.
    auth_secret: str = "replace-with-strong-secret"
    otp_ttl_seconds: int = 300
    otp_max_attempts: int = 5
    session_ttl_seconds: int = 30 * 24 * 3600

    # SMTP relay used to deliver sign-in codes. When [smtp_host] or
    # [smtp_from] is empty the code is written to the server log instead.
    smtp_host: str = ""
    smtp_port: int = 587
    smtp_username: str = ""
    smtp_password: str = ""
    smtp_from: str = "RSSMS <no-reply@rssms.rw>"
    smtp_starttls: bool = True
    smtp_timeout_seconds: int = 15

    model_config = {
        "env_file": ".env",
        "env_file_encoding": "utf-8",
        "extra": "ignore",
    }


settings = Settings()
