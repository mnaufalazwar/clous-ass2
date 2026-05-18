#!/bin/bash
# Amazon Linux 2023 — web tier (Flask on :5000)
set -euxo pipefail
exec > >(tee /var/log/user-data-web.log) 2>&1

dnf install -y python3-pip unzip

mkdir -p /opt/pdf-rag

# Retry s3 cp in case NAT gateway isn't ready yet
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
ENVEOF

cat >/etc/systemd/system/pdf-rag-web.service <<'UNIT'
[Unit]
Description=COMP5349 PDF RAG Web (Flask)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
EnvironmentFile=/etc/sysconfig/pdf-rag
WorkingDirectory=/opt/pdf-rag
# Start without Flask debug/reloader (stable under systemd). app.py is unchanged.
ExecStart=/usr/bin/python3 -c "import app as m; m.require_web_config(); m.init_db(); m.app.run(host=\"0.0.0.0\", port=5000, debug=False, use_reloader=False)"
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl enable pdf-rag-web.service
systemctl start pdf-rag-web.service
