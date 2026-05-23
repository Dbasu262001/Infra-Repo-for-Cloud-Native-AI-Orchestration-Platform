#!/bin/bash
# ==============================================================================
# Worker Node Bootstrap Script
# ==============================================================================
# This script runs automatically on EVERY new VMSS instance at first boot.
# Since the Packer-built image already has containerd, kubeadm, and kubelet
# pre-installed, this script's only job is to join the node to the cluster.
#
# Logs are written to /var/log/k8s-worker-init.log for debugging.
# A sentinel file /var/log/k8s-worker-init-complete is created on success.
# ==============================================================================
set -euo pipefail
exec > /var/log/k8s-worker-init.log 2>&1
echo "=== Worker bootstrap started at $(date) ==="

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 1 — Variables (injected by Terraform templatefile())
# ─────────────────────────────────────────────────────────────────────────────
CP_IP="10.0.1.10"
KUBEADM_TOKEN="${kubeadm_token}"
CA_HASH="${ca_cert_hash}"

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 2 — Wait for Control Plane API Server
# ─────────────────────────────────────────────────────────────────────────────
# Workers and the control plane may boot simultaneously. We poll the API server
# health endpoint every 15 seconds for up to 15 minutes (60 attempts).
# curl -sk: -s = silent (no progress), -k = skip TLS verification for health
# endpoint (the cluster is not trusted yet, we just need it to respond).
echo "--- Waiting for Control Plane at $CP_IP:6443 ---"
for i in $(seq 1 60); do
    if curl -sk --max-time 3 "https://$CP_IP:6443/healthz" 2>/dev/null | grep -q "ok"; then
        echo "Control plane is reachable after $i attempts"
        break
    fi
    if [ "$i" -eq 60 ]; then
        echo "ERROR: Control plane did not become ready after 15 minutes. Aborting."
        exit 1
    fi
    echo "Attempt $i/60: CP not ready yet — sleeping 15s"
    sleep 15
done

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 3 — Join the Kubernetes Cluster
# ─────────────────────────────────────────────────────────────────────────────
# --token:                        the bootstrap token (TTL=0 so it never expires)
# --discovery-token-ca-cert-hash: cryptographically verifies the control plane CA.
#                                 This is the SHA-256 of the CA public key, computed
#                                 in control_plane_init.sh and stored as a Terraform
#                                 variable. Using this (instead of --unsafe-skip-ca-
#                                 verification) prevents man-in-the-middle attacks.
echo "--- Joining Kubernetes cluster ---"
if [ -n "$CA_HASH" ]; then
    echo "CA hash provided — using secure discovery with CA verification"
    kubeadm join "$CP_IP:6443" \
        --token "$KUBEADM_TOKEN" \
        --discovery-token-ca-cert-hash "sha256:$CA_HASH"
else
    echo "WARNING: CA hash is empty (bootstrap phase). Using unsafe skip — re-apply Terraform with the real ca_cert_hash after CP boots to harden workers."
    kubeadm join "$CP_IP:6443" \
        --token "$KUBEADM_TOKEN" \
        --discovery-token-unsafe-skip-ca-verification
fi

touch /var/log/k8s-worker-init-complete
echo "=== Worker bootstrap COMPLETE at $(date) ==="
