# Démonstration jetable : liste tout ce que le contexte de build envoie au démon Docker
FROM alpine:3.20
COPY . /ctx
RUN ls -a /ctx
