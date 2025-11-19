#!/bin/bash
set -e

# Update system
yum update -y

# Install PostgreSQL 17 client
yum install -y postgresql17

# Create application user
useradd -m -s /bin/bash finance-app || true

# Create application directory
mkdir -p /opt/finance-tracker
cd /opt/finance-tracker

# Download binary from S3
aws s3 cp s3://${s3_bucket}/releases/${app_version}/finance-tracker ./finance-tracker --region us-east-1

# Make binary executable
chmod +x finance-tracker
chown finance-app:finance-app finance-tracker

# Create environment file
cat > /etc/finance-tracker.env << EOF
HTTP_ADDR=:8080
STORAGE=postgres
RDS_SECRET_NAME=${rds_secret_name}
DB_HOST=${db_host}
DB_PORT=${db_port}
DB_NAME=${db_name}
EOF

chmod 600 /etc/finance-tracker.env

# Create systemd service
cat > /etc/systemd/system/finance-tracker.service << 'SYSTEMD_EOF'
[Unit]
Description=Finance Tracker API
After=network.target

[Service]
Type=simple
User=finance-app
WorkingDirectory=/opt/finance-tracker
ExecStart=/opt/finance-tracker/finance-tracker
Restart=on-failure
RestartSec=10
EnvironmentFile=/etc/finance-tracker.env

[Install]
WantedBy=multi-user.target
SYSTEMD_EOF

# Start service
systemctl daemon-reload
systemctl enable finance-tracker
systemctl start finance-tracker

# Wait for service to be healthy
sleep 5
systemctl status finance-tracker
