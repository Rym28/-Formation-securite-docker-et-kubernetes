# ── Étape 1 : build — JDK + Maven ne quittent jamais cette étape ─────────
# À COMPLÉTER : remplace <DIGEST_MAVEN> par le digest affiché à l'étape 1 (sha256:…)
FROM maven:3.9.11-eclipse-temurin-21@<DIGEST_MAVEN> AS build
WORKDIR /workspace
COPY pom.xml .
COPY src src
RUN mvn -B -DskipTests package

# ── Étape 2 : exécution — JRE seul, base Alpine, épinglée par digest ─────
# À COMPLÉTER : le tag de l'image JRE, puis <DIGEST_JRE>
FROM eclipse-temurin:________@<DIGEST_JRE>
LABEL org.opencontainers.image.title="campus-backend" \
      org.opencontainers.image.source="https://github.com/<TON_COMPTE>/campus-app-securite"

# Utilisateur dédié, UID fixe (> 10000), sans mot de passe, sans home, sans shell de connexion
RUN addgroup -S -g 10001 campus \
 && adduser -S -D -H -u 10001 -G campus -s /sbin/nologin campus

WORKDIR /app
# Le JAR appartient à root et n'est qu'en lecture : le processus applicatif ne peut pas le remplacer
COPY --from=build --chown=root:root --chmod=0444 /workspace/target/campus-backend-0.0.1-SNAPSHOT.jar /app/app.jar

# À COMPLÉTER : l'utilisateur non-root, en valeurs numériques UID:GID
USER ________

EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s --start-period=60s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8080/actuator/health/liveness >/dev/null || exit 1
ENTRYPOINT ["java", "-XX:MaxRAMPercentage=75", "-jar", "/app/app.jar"]
