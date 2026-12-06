FROM python:3.12-slim
# Node.js für die Abo-Programme Claude Code und Codex (KI über die Abos statt API-Schlüssel)
RUN apt-get update \
    && apt-get install -y --no-install-recommends nodejs npm ca-certificates \
    && npm install -g @openai/codex @anthropic-ai/claude-code \
    && npm cache clean --force \
    && rm -rf /var/lib/apt/lists/*
RUN pip install --no-cache-dir uv==0.11.6
WORKDIR /app
ENV UV_COMPILE_BYTECODE=1 UV_LINK_MODE=copy PATH="/app/.venv/bin:$PATH"
COPY pyproject.toml uv.lock ./
RUN uv sync --frozen --no-dev
COPY hausplaner ./hausplaner
# Echtes Home: dort speichern claude und codex ihren Login (Volume cli-auth).
RUN useradd --system --create-home --home-dir /home/app app
USER app
ENV PORT=8080 HOME=/home/app
EXPOSE 8080
CMD ["sh", "-c", "exec uvicorn hausplaner.main:app --host 0.0.0.0 --port ${PORT:-8080}"]
