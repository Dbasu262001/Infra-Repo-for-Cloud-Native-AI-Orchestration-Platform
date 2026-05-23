#!/bin/bash
set -euo pipefail
exec > /var/log/k8s-cp-init.log 2>&1
echo "=== Control Plane bootstrap started at $(date) ==="

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 1 — Variables
# ─────────────────────────────────────────────────────────────────────────────
CP_IP="10.0.1.10"
KUBEADM_TOKEN="${kubeadm_token}"
CP_IDENTITY_CLIENT_ID="${cp_identity_client_id}"
KEY_VAULT_NAME="${key_vault_name}"
POD_CIDR="192.168.0.0/16"

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 2 — ETCD & PKI Data Disk Mounting (Crash Recovery)
# ─────────────────────────────────────────────────────────────────────────────
ETCD_DISK="/dev/disk/azure/scsi1/lun0"
MOUNT_POINT="/mnt/k8s-data"

echo "--- Waiting for Data Disk at $ETCD_DISK ---"
for i in {1..30}; do
    if [ -b "$ETCD_DISK" ]; then
        echo "Disk appeared after $i seconds"
        break
    fi
    if [ "$i" -eq 30 ]; then
        echo "ERROR: etcd disk $ETCD_DISK did not appear within 30 seconds. Aborting."
        exit 1
    fi
    sleep 1
done

if ! blkid "$ETCD_DISK" | grep -q "ext4"; then
    echo "--- Formatting etcd disk ---"
    mkfs.ext4 "$ETCD_DISK"
fi

mkdir -p "$MOUNT_POINT"
if ! mount | grep -q "$MOUNT_POINT"; then
    echo "--- Mounting etcd disk ---"
    echo "$ETCD_DISK $MOUNT_POINT ext4 defaults,nofail 0 2" >> /etc/fstab
    mount "$MOUNT_POINT"
fi

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 3 — Kubeadm Init or Recover
# ─────────────────────────────────────────────────────────────────────────────
if [ ! -d "$MOUNT_POINT/etcd" ]; then
    echo "--- First time setup: initializing cluster ---"
    
    # Create directories on the persistent disk
    mkdir -p "$MOUNT_POINT/etcd"
    mkdir -p "$MOUNT_POINT/kubernetes"
    mkdir -p "$MOUNT_POINT/kubelet"
    
    # Bind mount them so kubeadm uses the persistent disk
    mkdir -p /var/lib/etcd /etc/kubernetes /var/lib/kubelet
    echo "$MOUNT_POINT/etcd /var/lib/etcd none bind 0 0" >> /etc/fstab
    echo "$MOUNT_POINT/kubernetes /etc/kubernetes none bind 0 0" >> /etc/fstab
    echo "$MOUNT_POINT/kubelet /var/lib/kubelet none bind 0 0" >> /etc/fstab
    mount /var/lib/etcd
    mount /etc/kubernetes
    mount /var/lib/kubelet

    kubeadm init \
        --apiserver-advertise-address="$CP_IP" \
        --pod-network-cidr="$POD_CIDR" \
        --token="$KUBEADM_TOKEN" \
        --token-ttl=0

    # ─────────────────────────────────────────────────────────────────────────────
    # SECTION 4 — Post-Init Setup
    # ─────────────────────────────────────────────────────────────────────────────
    echo "--- Setting up kubeconfig ---"
    mkdir -p /home/dharmes_cp/.kube
    cp /etc/kubernetes/admin.conf /home/dharmes_cp/.kube/config
    chown dharmes_cp:dharmes_cp /home/dharmes_cp/.kube/config

    mkdir -p /root/.kube
    cp /etc/kubernetes/admin.conf /root/.kube/config
    export KUBECONFIG=/etc/kubernetes/admin.conf

    echo "--- Installing Calico CNI ---"
    kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/v3.28.0/manifests/calico.yaml

    echo "--- Installing Metrics Server ---"
    kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
    kubectl patch deployment metrics-server -n kube-system --type='json' \
        -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]'

    echo "--- Deploying Cluster Autoscaler ---"
    cat > /tmp/cluster-autoscaler.yaml << 'CAEOF'
${autoscaler_yaml_content}
CAEOF
    kubectl apply -f /tmp/cluster-autoscaler.yaml

    echo "--- Installing NGINX Ingress Controller ---"
    kubectl apply -f https://raw.githubusercontent.com/kubernetes/ingress-nginx/controller-v1.10.1/deploy/static/provider/baremetal/deploy.yaml
    
    # Patch the Ingress Controller to expose NodePorts for both Load Balancers.
    #   Backend LB  (dev-app-lb):      30080 → Nginx HTTP,  30443 → Nginx HTTPS
    #   Frontend LB (dev-frontend-lb): 30082 → Nginx HTTP,  30445 → Nginx HTTPS
    #
    # Azure constraint: two LBs on the same VMSS NIC cannot use the same backend port.
    # By using distinct NodePorts per LB, the constraint is satisfied while both LBs
    # still forward traffic to the same Nginx controller (which routes by Host header).
    kubectl patch service ingress-nginx-controller -n ingress-nginx --type='json' -p='[
      {"op":"replace","path":"/spec/ports/0/nodePort","value":30080},
      {"op":"replace","path":"/spec/ports/1/nodePort","value":30443},
      {"op":"add","path":"/spec/ports/-","value":{"name":"http-frontend","port":8082,"targetPort":80,"nodePort":30082,"protocol":"TCP"}},
      {"op":"add","path":"/spec/ports/-","value":{"name":"https-frontend","port":8445,"targetPort":443,"nodePort":30445,"protocol":"TCP"}}
    ]'

    echo "--- Installing Cert-Manager ---"
    kubectl apply -f https://github.com/cert-manager/cert-manager/releases/download/v1.14.4/cert-manager.yaml

    # Wait explicitly for cert-manager webhook deployment to be fully available
    # before attempting to create the ClusterIssuer (which is webhook-validated).
    echo "--- Waiting for cert-manager webhook to be fully ready ---"
    kubectl wait deployment/cert-manager-webhook \
        -n cert-manager \
        --for=condition=Available \
        --timeout=180s || true
    # Extra buffer: even after Deployment is Available, the MutatingWebhookConfiguration
    # may take a few more seconds to register. A short sleep avoids a race condition.
    sleep 15

    # The webhooks take a few seconds to start; retry logic for ClusterIssuer
    echo "--- Creating Let's Encrypt ClusterIssuer ---"
    cat > /tmp/cluster-issuer.yaml << 'CIEOF'
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata:
  name: letsencrypt-prod
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: dharmescoding@gmail.com
    privateKeySecretRef:
      name: letsencrypt-prod-account-key
    solvers:
    - http01:
        ingress:
          ingressClassName: nginx
CIEOF

    # Retry applying the ClusterIssuer until the Cert-Manager webhook is ready
    # 18 attempts × 10s = up to 3 minutes
    for i in {1..18}; do
        if kubectl apply -f /tmp/cluster-issuer.yaml; then
            echo "ClusterIssuer created successfully."
            break
        fi
        echo "Waiting for Cert-Manager webhooks to be ready... ($i/18)"
        sleep 10
    done


else
    echo "--- Crash recovery: restoring from persistent disk ---"
    
    mkdir -p /var/lib/etcd /etc/kubernetes /var/lib/kubelet
    echo "$MOUNT_POINT/etcd /var/lib/etcd none bind 0 0" >> /etc/fstab
    echo "$MOUNT_POINT/kubernetes /etc/kubernetes none bind 0 0" >> /etc/fstab
    echo "$MOUNT_POINT/kubelet /var/lib/kubelet none bind 0 0" >> /etc/fstab
    mount /var/lib/etcd
    mount /etc/kubernetes
    mount /var/lib/kubelet
    
    # Restart kubelet to pick up the restored /etc/kubernetes manifests and certs
    systemctl restart kubelet
    
    echo "--- Setting up kubeconfig ---"
    mkdir -p /home/dharmes_cp/.kube
    cp /etc/kubernetes/admin.conf /home/dharmes_cp/.kube/config
    chown dharmes_cp:dharmes_cp /home/dharmes_cp/.kube/config
    
    export KUBECONFIG=/etc/kubernetes/admin.conf
fi

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 4.5 — Upload Kubeconfig to Azure Key Vault (first boot only)
# ─────────────────────────────────────────────────────────────────────────────
# The sentinel file /var/log/kv-upload-complete is written after a successful
# upload. On crash-recovery reboots the kubeconfig is already in Key Vault, so
# we skip the ~60s Azure CLI install + re-upload entirely.
if [ ! -f /var/log/kv-upload-complete ]; then
    echo "--- Installing Azure CLI ---"
    curl -sL https://aka.ms/InstallAzureCLIDeb | bash

    echo "--- Logging into Azure via Managed Identity ---"
    az login --identity --client-id "$CP_IDENTITY_CLIENT_ID"

    echo "--- Uploading kubeconfig to Key Vault ---"
    az keyvault secret set --vault-name "$KEY_VAULT_NAME" \
        --name "kubeconfig" \
        --file /etc/kubernetes/admin.conf \
        --output none

    touch /var/log/kv-upload-complete
    echo "--- Kubeconfig successfully uploaded to Key Vault! ---"
else
    echo "--- Kubeconfig already uploaded to Key Vault (sentinel found) — skipping. ---"
fi

# ─────────────────────────────────────────────────────────────────────────────
# SECTION 5 — Write join info to a known file
# ─────────────────────────────────────────────────────────────────────────────
# openssl pkey replaces the deprecated openssl rsa command (works for RSA and EC keys)
CA_HASH=$(openssl x509 -pubkey -noout -in /etc/kubernetes/pki/ca.crt \
    | openssl pkey -pubin -outform der 2>/dev/null \
    | openssl dgst -sha256 -hex | sed 's/^.* //')

echo "=== K8s CLUSTER JOIN INFO ==="         >> /var/log/k8s-cp-init.log
echo "CP_IP:          $CP_IP"               >> /var/log/k8s-cp-init.log
echo "KUBEADM_TOKEN:  $KUBEADM_TOKEN"       >> /var/log/k8s-cp-init.log
echo "CA_HASH:        sha256:$CA_HASH"      >> /var/log/k8s-cp-init.log
echo "JOIN CMD: kubeadm join $CP_IP:6443 \
  --token $KUBEADM_TOKEN \
  --discovery-token-ca-cert-hash sha256:$CA_HASH" >> /var/log/k8s-cp-init.log

touch /var/log/k8s-cp-init-complete
echo "=== Control Plane bootstrap COMPLETE at $(date) ==="
