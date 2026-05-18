#!/bin/bash
# Amazon Linux 2023 — worker tier (SQS consumer)
set -euxo pipefail
exec > >(tee /var/log/user-data-worker.log) 2>&1

dnf install -y python3-pip unzip

mkdir -p /opt/pdf-rag

for i in 1 2 3 4 5; do
  aws s3 cp "s3://${s3_bucket}/bootstrap/app.zip" /tmp/app.zip --region "${region}" && break
  echo "s3 cp attempt $i failed, retrying in 15s..."
  sleep 15
done

unzip -o /tmp/app.zip -d /opt/pdf-rag
cd /opt/pdf-rag
python3 -m pip install -r requirements.txt

install -m 0600 /dev/stdin /etc/sysconfig/pdf-rag <<'ENVEOF'
AWS_REGION=${region}
S3_BUCKET_NAME=${s3_bucket}
DATABASE_URL=${database_url}
FIXED_SIZE_QUEUE_URL=${fixed_size_queue_url}
PARAGRAPH_AWARE_QUEUE_URL=${paragraph_aware_queue_url}
ENVEOF

cat >/etc/systemd/system/pdf-rag-worker.service <<'UNIT'
[Unit]
Description=COMP5349 PDF RAG Worker
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/sysconfig/pdf-rag
WorkingDirectory=/opt/pdf-rag
ExecStart=/usr/bin/python3 -u /opt/pdf-rag/${worker_script}
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable pdf-rag-worker.service
systemctl start pdf-rag-worker.service
