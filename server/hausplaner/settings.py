from collections.abc import Mapping
from dataclasses import dataclass, field


@dataclass(frozen=True)
class Settings:
    app_token: str = field(default="", repr=False)
    anthropic_api_key: str = field(default="", repr=False)
    openai_api_key: str = field(default="", repr=False)
    anthropic_model: str = "claude-opus-5-5"
    anthropic_effort: str = "medium"
    openai_model: str = "gpt-5"
    port: int = 8080
    env: Mapping[str, str] | None = field(default=None, repr=False)

    @classmethod
    def from_env(cls, env: Mapping[str, str]) -> "Settings":
        return cls(
            app_token=env.get("APP_TOKEN", ""),
            anthropic_api_key=env.get("ANTHROPIC_API_KEY", ""),
            openai_api_key=env.get("OPENAI_API_KEY", ""),
            anthropic_model=env.get("ANTHROPIC_MODEL") or "claude-opus-5-5",
            anthropic_effort=env.get("ANTHROPIC_EFFORT") or "medium",
            openai_model=env.get("OPENAI_MODEL") or "gpt-5",
            port=int(env.get("PORT") or 8080),
            env=dict(env),
        )

    def task_provider(self, task: str) -> str | None:
        """Konfigurierte Standard-KI für eine Aufgabe (TASK_<NAME>_PROVIDER)."""
        return (self.env or {}).get(f"TASK_{task.upper()}_PROVIDER") or None
