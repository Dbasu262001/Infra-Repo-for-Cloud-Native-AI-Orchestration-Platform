with open('/home/semrahd/Desktop/Infrastructure_Azure/Infra/envs/dev/control_plane.tf', 'r') as f:
    lines = f.readlines()

new_content = """    # ── Control Plane cloud-init ──────────────────────────────────────────────
    # This script runs once on first boot and fully automates:
    #   1. OS hardening (swap off, kernel modules, sysctl)
    #   2. containerd installation and SystemdCgroup configuration
    #   3. kubeadm / kubelet / kubectl installation
    #   4. kubeadm init with a pre-set bootstrap token (so workers can auto-join)
    #   5. Calico CNI installation
    #   6. Metrics Server installation
    #   7. Kubernetes Cluster Autoscaler deployment (Azure provider, VMSS)
    # All output is logged to /var/log/k8s-cp-init.log
    custom_data = base64encode(templatefile("${path.module}/scripts/control_plane_init.sh", {
      kubeadm_token = var.kubeadm_token
      autoscaler_yaml_content = templatefile("${path.module}/scripts/cluster-autoscaler.yml", {
        vmss_name            = "dev-worker-vmss"
        subscription_id      = data.azurerm_subscription.current.subscription_id
        tenant_id            = data.azurerm_subscription.current.tenant_id
        resource_group       = var.dev_resource_group
        autoscaler_client_id = azurerm_user_assigned_identity.k8s_autoscaler.client_id
      })
    }))
"""

final_lines = lines[:45] + [new_content] + lines[374:]

with open('/home/semrahd/Desktop/Infrastructure_Azure/Infra/envs/dev/control_plane.tf', 'w') as f:
    f.writelines(final_lines)
