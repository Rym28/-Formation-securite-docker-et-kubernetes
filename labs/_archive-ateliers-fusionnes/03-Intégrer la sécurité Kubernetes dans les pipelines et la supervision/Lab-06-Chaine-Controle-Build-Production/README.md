
# CyberWatch DevSecOps Lab - Single Branch Workflow

## Overview

This lab guides you through building a **complete, secure CI/CD pipeline** for the CyberWatch application - a Flask dashboard that simulates a real-time cybersecurity threat feed. You'll start with a basic (intentionally vulnerable) pipeline and evolve it to **12 automated security jobs** covering:

- Source code analysis
- Dependency scanning
- Docker image scanning
- Cryptographic image signing
- Security policy enforcement in Kubernetes

**The absolute rule of this lab: nothing reaches production without passing the entire security chain.**

---

## Application Architecture

CyberWatch is a Python (Flask) web application with the following HTTP endpoints:

| Endpoint       | Description                                          |
|----------------|------------------------------------------------------|
| `/`            | Main dashboard                                       |
| `/api/threats` | Returns a JSON list of simulated threats             |
| `/api/stats`   | Returns real-time metrics                            |
| `/health`      | Liveness endpoint - responds OK if app is running    |
| `/ready`       | Readiness endpoint - responds OK if app is ready     |

**Liveness vs Readiness**: Kubernetes uses `/health` to determine if the pod is alive (restarts if not), and `/ready` to determine if it can receive traffic (excludes from load balancer if not).

---

## Part 1 - Setting Up the Application

### 1.1 Create Project Structure

```bash
sudo apt-get update
sudo apt-get install -y tree
mkdir -p cyberwatch/templates
cd cyberwatch
```

### 1.2 Define Python Dependencies (`requirements.txt`)

Create `requirements.txt` with exact versions:

```
flask==3.0.3
gunicorn==22.0.0
```

### 1.3 Get CyberWatch Source Code

```bash
git clone https://github.com/hafedh049/recons.git

cp recons/app/app.py .
cp -r recons/app/templates .
mkdir k8s
mkdir -p .github/workflows/
cp recons/k8s/deployment.yaml k8s/deployment.yaml
cp recons/.github/workflows/pipeline-insecure.yaml .github/workflows/pipeline.yaml

rm -rf recons
```

Expected structure:
```
cyberwatch/
├── .github/workflows/pipeline.yaml
├── app.py
├── k8s/deployment.yaml
├── requirements.txt
└── templates/index.html
```

### 1.4 Create the Dockerfile

Create a multi-stage, secure Dockerfile:

```dockerfile
# ---- Build stage -------------------------------------------------------
FROM python:3.12-alpine AS builder

WORKDIR /build
RUN apk upgrade --no-cache

COPY requirements.txt .
RUN pip3 install --no-cache-dir --prefix=/install -r requirements.txt

# ---- Runtime stage -----------------------------------------------------
FROM python:3.12-alpine AS runtime

LABEL org.opencontainers.image.title="CyberWatch"

RUN apk upgrade --no-cache && \
    addgroup -S appgroup && \
    adduser -S appuser -G appgroup

WORKDIR /app

COPY --from=builder /install /usr/local
COPY --chown=appuser:appgroup app.py ./
COPY --chown=appuser:appgroup templates/ ./templates/

USER appuser

EXPOSE 8080
ENV PORT=8080

HEALTHCHECK --interval=30s --timeout=3s CMD wget -qO- http://localhost:8080/health || exit 1

CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "2", \
     "--threads", "2", "--timeout", "60", \
     "--access-logfile", "-", "--error-logfile", "-", "app:app"]
```

### 1.5 Create `.dockerignore`

```
__pycache__
*.pyc
.env
.git
.github
*.md
tests/
k8s/
```

### 1.6 Test the Application on EC2

```bash
pip3 install flask gunicorn --break-system-packages
python3 app.py
```

In a second terminal, test the endpoints:

```bash
curl http://localhost:8080/api/stats
curl "http://localhost:8080/api/threats?count=3"
```

Stop the application with `Ctrl+C` when done.

---

## Part 2 - GitHub Repository and Initial Pipeline

### 2.1 Create GitHub Repository

1. Go to [github.com/new](https://github.com/new)
2. Repository name: `cyberwatch-devsecops`
3. Visibility: `Private`
4. Don't add a README file
5. Click **Create repository**

### 2.2 Initialize Git and Push Code

Install GitHub CLI and authenticate:

```bash
sudo apt-get update
sudo apt-get install -y gh tree
gh auth login
# Follow prompts to authenticate with your GitHub Personal Access Token
```

Push the code:

```bash
git init
git add .
git commit -m "feat: CyberWatch initial commit"
git remote add origin https://github.com/<USERNAME>/cyberwatch-devsecops.git
git branch -M main
git push -u origin main
```

### 2.3 Configure GitHub Secrets

Go to **Settings** > **Secrets and variables** > **Actions** > **New repository secret**:

| Secret                | Value                                                |
|-----------------------|-------------------------------------------------------|
| `DOCKERHUB_USERNAME`  | Your Docker Hub username                              |
| `DOCKERHUB_TOKEN`     | Docker Hub Read & Write token (see guide below)       |
| `VM_HOST`             | Public IP of your EC2 instance                        |
| `VM_SSH_KEY`          | Content of your `.pem` SSH private key                |
| `DISCORD_WEBHOOK_URL` | Discord webhook URL (see guide below)                 |

Also create a **Variable** (not a secret):

| Variable                | Value |
|-------------------------|--------|
| `DISCORD_NOTIFICATIONS` | `true` |

#### Getting Docker Hub Token

1. Log in to [hub.docker.com](https://hub.docker.com)
2. Click your avatar > **Account Settings**
3. Left menu > **Personal access tokens**
4. Click **Generate new token**
5. Set description, expiration, and **Read & Write** permissions
6. Copy the token immediately (it won't be shown again)

#### Getting Discord Webhook URL

1. Create a Discord account or use an existing one
2. Create a server or use an existing one
3. Right-click a channel > **Edit Channel** > **Integrations**
4. Click **Webhooks** > **New Webhook**
5. Name it and click **Copy Webhook URL**

### 2.4 Configure Kubernetes Manifest

Update the deployment file with your Docker Hub username:

```bash
sed -i 's/DOCKERHUB_USERNAME/<your-username>/g' k8s/deployment.yaml
```

### 2.5 Deploy Initial Pipeline

Push the initial insecure pipeline:

```bash
git add .
git commit -m "ci: initial pipeline + k8s manifests"
git push origin main
```

Go to **GitHub** > **Actions** to see the pipeline running.

---

## Part 3 - Full Security Pipeline

### 3.1 Pipeline Architecture Overview

The secure pipeline is organized in parallel then sequential phases:

```
Phase 1 - Before Build (5 parallel jobs):
  sast     ----------------------------------------+
  sca      ----------------------------------------+
  hadolint ----------------------------------------+--> build
  kubesec  ----------------------------------------+
  checkov  ----------------------------------------+

Phase 2 - After Build (3 parallel jobs):
  build --> trivy      ---+
            sbom       ---+--> sign
            smoke-test ---+
```

| Job          | Tool(s)            | What it analyzes                                   |
|--------------|---------------------|----------------------------------------------------|
| `sast`       | Bandit + Semgrep    | Python code - injections, weak crypto, secrets     |
| `sca`        | Safety              | Python dependencies - checks requirements.txt      |
| `hadolint`   | Hadolint            | Dockerfile - best practices, pinned versions       |
| `kubesec`    | Kubesec             | K8s manifest - calculates security score           |
| `checkov`    | Checkov             | K8s manifest - checks against 500+ rules           |
| `build`      | Docker              | Builds multi-stage image and saves as artifact     |
| `trivy`      | Trivy               | Built image - scans for CVEs in OS and libraries   |
| `sbom`       | Syft                | Generates complete component inventory             |
| `smoke-test` | curl                | Starts image and tests /health endpoint            |
| `sign`       | Docker + Docker Hub | Tags, pushes image to Docker Hub after validation  |

### 3.2 Deploy Full Security Pipeline

```bash
git clone https://github.com/hafedh049/recons.git
cp recons/.github/workflows/pipeline.yaml .github/workflows/pipeline.yaml
rm -rf recons

git add .github/workflows/pipeline.yaml
git commit -m "ci: full 10-job security pipeline"
git push origin main
```

Go to **GitHub** > **Actions** to watch the execution.

---

## Part 4 - Kubernetes Security

### 4.1 Deploy CyberWatch to Kubernetes

```bash
kubectl create namespace production
kubectl apply -f k8s/deployment.yaml
kubectl get pods -n production
kubectl get svc -n production
```

Access the dashboard at `http://<IP_EC2>:30080`.

### 4.2 Dedicated ServiceAccount (Least Privilege)

```bash
kubectl apply -f - << 'YAML'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: cyberwatch-sa
  namespace: production
automountServiceAccountToken: false
YAML

kubectl patch deployment cyberwatch -n production \
  --patch '{"spec":{"template":{"spec":{"serviceAccountName":"cyberwatch-sa"}}}}'
```

Verify limited permissions:

```bash
kubectl auth can-i get pods \
  --as=system:serviceaccount:production:cyberwatch-sa -n production
# Expected: "no"

kubectl auth can-i list secrets \
  --as=system:serviceaccount:production:cyberwatch-sa -n production
# Expected: "no"
```

### 4.3 NetworkPolicies: Network Isolation

```bash
kubectl apply -f - << 'YAML'
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: deny-all-ingress
  namespace: production
spec:
  podSelector: {}
  policyTypes:
    - Ingress

---
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: allow-external-to-cyberwatch
  namespace: production
spec:
  podSelector:
    matchLabels:
      app: cyberwatch
  policyTypes:
    - Ingress
  ingress:
    - ports:
        - protocol: TCP
          port: 8080
YAML
```

Test isolation:

```bash
kubectl run test-isolation \
  --image=curlimages/curl:8.11.0 \
  --restart=Never \
  -n production \
  -- sh -c "curl -s --max-time 5 http://cyberwatch/health && echo OK || echo BLOQUE"

sleep 10
kubectl logs test-isolation -n production
# Expected: "BLOQUE"

kubectl delete pod test-isolation -n production
```

### 4.4 OPA Gatekeeper: Admission Control

```bash
kubectl apply -f https://raw.githubusercontent.com/open-policy-agent/gatekeeper/release-3.14/deploy/gatekeeper.yaml
kubectl get pods -n gatekeeper-system -w
# Ctrl+C to exit when all pods are "Running"
```

#### Policy 1 - Block `:latest` Tag

```bash
kubectl apply -f - << 'YAML'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8sdisallowlatest
spec:
  crd:
    spec:
      names:
        kind: K8sDisallowLatest
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8sdisallowlatest
        violation[{"msg": msg}] {
          container := input.review.object.spec.containers[_]
          endswith(container.image, ":latest")
          msg := sprintf("Container '%v' : :latest tag not allowed", [container.name])
        }

---
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sDisallowLatest
metadata:
  name: disallow-latest-tag
spec:
  match:
    kinds:
      - apiGroups: ["apps"]
        kinds: ["Deployment"]
YAML
```

#### Policy 2 - Require Non-Root Execution

```bash
kubectl apply -f - << 'YAML'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8snonroot
spec:
  crd:
    spec:
      names:
        kind: K8sNonRoot
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8snonroot
        violation[{"msg": msg}] {
          not input.review.object.spec.securityContext.runAsNonRoot
          msg := "Pod must define spec.securityContext.runAsNonRoot: true"
        }

---
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sNonRoot
metadata:
  name: require-non-root
spec:
  match:
    kinds:
      - apiGroups: ["apps"]
        kinds: ["Deployment"]
YAML
```

#### Policy 3 - Require Resource Limits

```bash
kubectl apply -f - << 'YAML'
apiVersion: templates.gatekeeper.sh/v1
kind: ConstraintTemplate
metadata:
  name: k8srequiredresources
spec:
  crd:
    spec:
      names:
        kind: K8sRequiredResources
  targets:
    - target: admission.k8s.gatekeeper.sh
      rego: |
        package k8srequiredresources
        violation[{"msg": msg}] {
          container := input.review.object.spec.containers[_]
          not container.resources.limits.cpu
          msg := sprintf("Container '%v' : limits.cpu required", [container.name])
        }
        violation[{"msg": msg}] {
          container := input.review.object.spec.containers[_]
          not container.resources.limits.memory
          msg := sprintf("Container '%v' : limits.memory required", [container.name])
        }

---
apiVersion: constraints.gatekeeper.sh/v1beta1
kind: K8sRequiredResources
metadata:
  name: require-resource-limits
spec:
  match:
    kinds:
      - apiGroups: ["apps"]
        kinds: ["Deployment"]
YAML
```

#### Test Validation - Non-Compliant Deployment

```bash
kubectl apply -f - << 'YAML'
apiVersion: apps/v1
kind: Deployment
metadata:
  name: bad-deploy
  namespace: production
spec:
  selector:
    matchLabels:
      app: bad
  template:
    metadata:
      labels:
        app: bad
    spec:
      containers:
        - name: bad
          image: nginx:latest
YAML
```

Expected error:
```
Error from server (Forbidden):
[disallow-latest-tag] Container 'bad' : :latest tag not allowed
[require-non-root] Pod must define spec.securityContext.runAsNonRoot: true
[require-resource-limits] Container 'bad' : limits.cpu required
[require-resource-limits] Container 'bad' : limits.memory required
```

---

## Part 5 - Production Deployment

### 5.1 Deploy to Production

Wait for the pipeline to be completely green in **GitHub** > **Actions**.

On the EC2 instance, deploy with the exact commit SHA:

```bash
SHA=<sha-of-the-commit>
# Replace with the actual commit SHA from GitHub

kubectl set image deployment/cyberwatch \
  cyberwatch=<DOCKERHUB_USERNAME>/cyberwatch:${SHA} \
  -n production

kubectl rollout status deployment/cyberwatch -n production
# Expected: "successfully rolled out"

curl http://localhost:30080/health
# Verify the application responds correctly
```

---

## Threat Coverage Matrix

| Threat                          | Tool                          | Phase         |
|---------------------------------|--------------------------------|---------------|
| Vulnerable Python code          | Bandit + Semgrep               | Before build  |
| CVEs in Python dependencies     | Safety                         | Before build  |
| Dockerfile bad practices        | Hadolint                       | Before build  |
| Insecure K8s manifest           | Kubesec + Checkov              | Before build  |
| CVEs in final image             | Trivy                          | After build   |
| Tampered image                  | Cosign keyless                 | Before push   |
| `:latest` tag in production     | Gatekeeper                     | K8s Admission |
| Pod running as root             | Gatekeeper + securityContext   | K8s Admission |
| Lateral movement between pods   | NetworkPolicy deny-all         | K8s Runtime   |
| Exposed K8s API token           | ServiceAccount automount=false | K8s Runtime   |

---

## Cleanup

```bash
kubectl delete namespace production --ignore-not-found
kubectl delete -f https://raw.githubusercontent.com/open-policy-agent/gatekeeper/release-3.14/deploy/gatekeeper.yaml 2>/dev/null || true
```

---

## Key Takeaways

- The single-branch workflow with a comprehensive security pipeline ensures all code is validated before deployment
- The 5 parallel jobs in phase 1 enable fast feedback - if any fails, the build is immediately blocked
- Images are never pushed to Docker Hub without being signed and fully scanned
- Gatekeeper provides the final line of defense, enforcing policies at the cluster level
- Network isolation follows the principle of least privilege
- Manual deployment with exact SHA ensures complete traceability from commit to production
