# Usage : source src/env.sh   (depuis la racine du dépôt, dans le terminal du service Onyxia)
# Définit les variables communes à toutes les étapes du pipeline.

# Version figée de F1DB : la release téléchargée le jour de l'ingestion.
# Voir https://github.com/f1db/f1db/releases ; reporter la même valeur dans le README.
export F1DB_VERSION="${F1DB_VERSION:-latest}"

# Bucket personnel Onyxia (= nom du namespace) et préfixe du projet
export BUCKET="${BUCKET:-$KUBERNETES_NAMESPACE}"
export PROJECT_PREFIX="${PROJECT_PREFIX:-bigdata_project}"
export S3_ROOT="s3://$BUCKET/$PROJECT_PREFIX"

# Identifiants S3 temporaires : on repart toujours du profil "default" (cf. lab module 03)
eval "$(aws configure export-credentials --profile default --format env)"
export S3_ENDPOINT_URL="$(aws configure get endpoint_url --profile default || echo "https://$AWS_S3_ENDPOINT")"
export AWS_REGION="${AWS_REGION:-$(aws configure get region --profile default || echo us-east-1)}"

echo "Namespace     : $KUBERNETES_NAMESPACE"
echo "S3 root       : $S3_ROOT"
echo "S3 endpoint   : $S3_ENDPOINT_URL"
echo "F1DB version  : $F1DB_VERSION"
