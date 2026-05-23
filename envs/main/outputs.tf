output "vpn_server_public_ip" {
    value       = azurerm_linux_virtual_machine.vpn_vm.public_ip_address
    description = "The public IP address of the VPN Server"
}

output "vpn_subnet_id" {
    value       = azurerm_subnet.vpn.id
    description = "The ID of the VPN subnet"
}
