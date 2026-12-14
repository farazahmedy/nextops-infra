module "rg" {
  source = "../../module/azurerm_resourcegroup"
  rg     = var.rg
}

module "vnet" {
  source       = "../../module/azurerm_vnet"
  depends_on   = [module.rg]
  nextops-vnet = var.nextops-vnet
}

module "subnet" {
  source     = "../../module/azurerm_subnet"
  depends_on = [module.vnet]
  subnet     = var.subnet
}

module "vm" {
  source     = "../../module/azurerm_virtual_linux_machine"
  depends_on = [module.subnet]
  vm         = var.vm
}
