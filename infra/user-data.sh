#!/bin/bash
set -euxo pipefail

# Install and start Docker
dnf install -y docker
systemctl enable --now docker

# Allow ec2-user to use Docker
usermod -aG docker ec2-user

# Install Docker Compose for all users
mkdir -p /usr/local/lib/docker/cli-plugins
curl -fSL --retry 3 \
  https://github.com/docker/compose/releases/download/v5.6.0/docker-compose-linux-x86_64 \
  -o /usr/local/lib/docker/cli-plugins/docker-compose

chmod +x /usr/local/lib/docker/cli-plugins/docker-compose

# Verify installation
docker --version
docker compose version