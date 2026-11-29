# campus-notifier

Petit service Flask qui envoie (en simulation) les e-mails de confirmation de candidature du Campus Summer Portal.

- `GET /health` : état du service (`status: UP`, et si un mot de passe SMTP est configuré).
- `POST /notify` avec `{"email": "...", "subject": "..."}` : notification simulée, journalisée (réponse `202`).

Le `Dockerfile` de ce dossier est **volontairement non sécurisé** : il sert de « Dockerfile existant » à durcir dans l'atelier fil rouge du Module 2 (atelier 04). Le mot de passe qu'il contient est factice.
