"""campus-notifier : envoie les notifications de candidature du Campus Summer Portal.

Démonstration : l'envoi d'e-mail est simulé (journalisé), aucun serveur SMTP n'est contacté.
"""
import logging
import os

from flask import Flask, jsonify, request

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
app = Flask(__name__)

SMTP_HOST = os.environ.get("SMTP_HOST", "smtp.horizon.example")
# Le mot de passe SMTP doit être fourni à l'exécution (variable ou fichier secret), jamais dans l'image.
SMTP_PASSWORD_FILE = os.environ.get("SMTP_PASSWORD_FILE", "/run/secrets/smtp_password")


def smtp_password_configured() -> bool:
    if os.environ.get("SMTP_PASSWORD"):
        return True
    return os.path.isfile(SMTP_PASSWORD_FILE)


@app.get("/health")
def health():
    return jsonify(status="UP", smtp_configured=smtp_password_configured())


@app.post("/notify")
def notify():
    payload = request.get_json(silent=True) or {}
    email = payload.get("email")
    subject = payload.get("subject", "Votre candidature Horizon Stages")
    if not email or "@" not in email:
        return jsonify(error="champ 'email' manquant ou invalide"), 400
    logging.info("Notification simulée via %s vers %s : %s", SMTP_HOST, email, subject)
    return jsonify(status="queued", to=email), 202


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", "5000")))
