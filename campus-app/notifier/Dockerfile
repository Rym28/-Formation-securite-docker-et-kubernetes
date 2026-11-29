# VOLONTAIREMENT NON SÉCURISÉ — démonstration
# Dockerfile livré « à la va-vite » par l'équipe Notifications : à durcir à l'atelier 04.
FROM python:latest

RUN apt-get update && apt-get install -y curl vim netcat-openbsd gcc

ENV SMTP_HOST=smtp.horizon.example
ENV SMTP_PASSWORD=Notif-Demo-2026-FACTICE

ADD . /app
WORKDIR /app

RUN pip install -r requirements.txt

EXPOSE 5000 22

CMD python app.py
