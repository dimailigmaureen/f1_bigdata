#!/usr/bin/env bash
# Lance l'ingestion bronze comme Job Kubernetes dans le namespace Onyxia.
# Usage (racine du dépôt) : source src/env.sh && bash src/ingest/run_ingest_job.sh
set -euo pipefail
cd "$(dirname "$0")/../.."

: "${BUCKET:?lancer source src/env.sh avant ce script}"

# 1) Script Python + configuration non secrète
kubectl create configmap f1-ingest-script \
  --from-file=download_f1db.py=src/ingest/download_f1db.py \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl create configmap f1-s3-config \
  --from-literal=AWS_ENDPOINT_URL="$S3_ENDPOINT_URL" \
  --from-literal=AWS_DEFAULT_REGION="$AWS_REGION" \
  --from-literal=BUCKET="$BUCKET" \
  --from-literal=PROJECT_PREFIX="$PROJECT_PREFIX" \
  --from-literal=F1DB_VERSION="$F1DB_VERSION" \
  --dry-run=client -o yaml | kubectl apply -f -

# 2) Identifiants S3 temporaires : jamais affichés, jamais commités (cf. lab module 03)
umask 077
aws configure export-credentials --profile default --format env-no-export \
  | grep -E '^AWS_(ACCESS_KEY_ID|SECRET_ACCESS_KEY|SESSION_TOKEN)=' > /tmp/f1-s3.env
kubectl create secret generic f1-s3-credentials --from-env-file=/tmp/f1-s3.env \
  --dry-run=client -o yaml | kubectl apply -f -
rm -f /tmp/f1-s3.env

# 3) (Re)lancement du Job : un Job terminé ne se relance pas, on le supprime d'abord
kubectl delete job f1-ingest-bronze --ignore-not-found
kubectl apply -f k8s/job-ingest-bronze.yaml
kubectl wait --for=condition=complete job/f1-ingest-bronze --timeout=300s

# 4) Trace d'exécution (à capturer : evidence/02 et 03)
echo "===== $(date '+%F %T %Z') namespace=$KUBERNETES_NAMESPACE"
kubectl get job,pods -l app.kubernetes.io/component=ingest
echo "===== logs initContainer download"
kubectl logs job/f1-ingest-bronze -c download
echo "===== logs container upload"
kubectl logs job/f1-ingest-bronze -c upload
