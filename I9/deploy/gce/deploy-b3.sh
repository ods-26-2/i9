#!/bin/bash
# Sobe o I9 de forma contínua numa VM do Compute Engine, ligado ao barramento
# B3 da nuvem (docker-compose.b3.yml + b3.env). Sem Kafka local, sem portas
# abertas e sem hora de término: a VM fica de pé até o teardown.
#
#   cd I9
#   cp b3.env.example b3.env      # se ainda não existir
#   ./deploy/gce/deploy-b3.sh
#
# Variáveis (todas opcionais):
#   VM_NAME       ods-i9-b3
#   ZONE          us-central1-a (mesma região do broker 34.66.235.91)
#   MACHINE_TYPE  e2-small
set -euo pipefail

VM_NAME="${VM_NAME:-ods-i9-b3}"
ZONE="${ZONE:-us-central1-a}"
MACHINE_TYPE="${MACHINE_TYPE:-e2-small}"

HERE="$(cd "$(dirname "$0")" && pwd)"
I9_DIR="$(cd "$HERE/../.." && pwd)"

ssh_vm() {
  gcloud compute ssh "$VM_NAME" --zone "$ZONE" --quiet --command "$1"
}

if [[ ! -f "$I9_DIR/b3.env" ]]; then
  echo "Falta $I9_DIR/b3.env (copie de b3.env.example)." >&2
  exit 1
fi

echo "==> criando a VM $VM_NAME ($MACHINE_TYPE, $ZONE), sem hora de término"
gcloud compute instances create "$VM_NAME" \
  --zone "$ZONE" \
  --machine-type "$MACHINE_TYPE" \
  --image-family debian-12 --image-project debian-cloud \
  --boot-disk-size 20GB \
  --metadata-from-file startup-script="$HERE/startup.sh"

echo "==> esperando o Docker ficar pronto na VM"
for _ in $(seq 60); do
  if ssh_vm "test -f /run/ods-docker-ready" 2>/dev/null; then
    break
  fi
  sleep 10
done
ssh_vm "test -f /run/ods-docker-ready"

echo "==> copiando o I9 (sem o dataset; b3.env incluído)"
tar -C "$I9_DIR" -cz \
  --exclude "PPE detection f.v9i.coco" --exclude "__pycache__" --exclude ".env" . \
  | gcloud compute ssh "$VM_NAME" --zone "$ZONE" --quiet \
      --command "rm -rf ~/i9 && mkdir -p ~/i9 && tar -xz -C ~/i9"

echo "==> subindo o I9 ligado ao B3"
ssh_vm "cd ~/i9 && sudo docker compose -f docker-compose.b3.yml up -d --build && sudo docker compose -f docker-compose.b3.yml ps"

cat <<EOF

Pronto. O I9 roda em $VM_NAME até ser excluído.
  logs:       gcloud compute ssh $VM_NAME --zone $ZONE -- 'cd ~/i9 && sudo docker compose -f docker-compose.b3.yml logs -f i9'
  atualizar:  COMPOSE_FILE=docker-compose.b3.yml VM_NAME=$VM_NAME ZONE=$ZONE ./deploy/gce/update.sh
  excluir:    gcloud compute instances delete $VM_NAME --zone $ZONE
EOF
