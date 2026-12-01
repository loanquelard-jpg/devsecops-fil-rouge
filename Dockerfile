# Étape 1 : installation des dépendances dans un environnement virtuel isolé.
FROM python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016 AS deps
ENV PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1
COPY app/requirements.txt /tmp/requirements.txt
RUN python -m venv /opt/venv \
 && /opt/venv/bin/pip install --no-cache-dir -r /tmp/requirements.txt

# Étape 2 : image finale minimale, sans outil de build, sans secret, sans root.
FROM python:3.12-slim@sha256:5b5fe805d367f8f5a359ded6ab2652b7f9a206453ee6ee789c0045ba6ec15016
ENV PATH=/opt/venv/bin:$PATH \
    PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    CANTINE_DB=/data/cantine.db
RUN useradd --uid 10001 --no-log-init --no-create-home --shell /usr/sbin/nologin cantine \
 && mkdir /data \
 && chown 10001:10001 /data
COPY --from=deps /opt/venv /opt/venv
COPY app/app.py /app/app.py
WORKDIR /app
USER 10001
EXPOSE 5000
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD ["python", "-c", "import urllib.request; urllib.request.urlopen('http://127.0.0.1:5000/health', timeout=2)"]
# Les secrets (SECRET_KEY, PAYMENT_API_KEY) sont fournis au lancement, jamais dans l'image.
CMD ["python", "app.py"]
