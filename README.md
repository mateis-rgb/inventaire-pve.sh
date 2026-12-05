# inventaire-pve.sh

Script d'inventaire pour un hôte Proxmox VE. Il répertorie l'hôte lui-même, tous les conteneurs LXC et toutes les machines virtuelles QEMU/KVM, avec pour chacun : id, type, hostname, statut, adresses IP et services actifs (hors services de base Linux).

## Prérequis

- À exécuter en root sur l'hôte Proxmox VE, pas dans un conteneur ou une VM
- jq, installé automatiquement avec le flag --init s'il manque
- nmap recommandé, pour détecter les services des VM qui n'ont pas le qemu-guest-agent
- qemu-guest-agent installé dans les VM pour des résultats complets côté VM

## Utilisation

```bash
./inventaire-pve.sh                  # écrit ./pve-inventory.json
./inventaire-pve.sh /tmp/scan.json   # écrit le JSON dans le fichier indiqué
./inventaire-pve.sh --ps             # affiche un tableau dans le terminal, façon docker ps
./inventaire-pve.sh --init           # installe jq (apt install -y jq) s'il est absent
```

Les flags sont cumulables, par exemple : `./inventaire-pve.sh --init --ps`

## Exemple de sortie --ps

```text
ID    TYPE  HOSTNAME  STATUS   IPS            SERVICES
host  pve   pve       running  192.168.1.10   pveproxy,pvedaemon,pvestatd
101   lxc   nginx     running  10.0.0.15      nginx
102   lxc   db        running  10.0.0.16      mariadb
200   qemu  vm1       running  10.0.0.20      http,mysql
```

## Exemple de JSON

```json
[
  {
    "id": "101",
    "type": "lxc",
    "hostname": "nginx",
    "status": "running",
    "ips": ["10.0.0.15"],
    "services": ["nginx"]
  }
]
```

## Comment ça marche

- Hôte et conteneurs LXC : les IP sont lues directement (ip addr, ou baux DHCP dnsmasq de PVE en repli), les services viennent des unités systemd actives et des processus en écoute (ss -tlnp)
- VM QEMU : les IP viennent du qemu-guest-agent, ou des baux DHCP en repli, les services d'un scan nmap -sV si l'agent est absent
- Les conteneurs et VM arrêtés apparaissent avec leur statut mais sans IP ni services
- Les services de base Linux sont exclus via la variable BASE_RX en haut du script, modifiable à volonté
- Une barre de progression s'affiche sur stderr pendant le scan
- Les couleurs sont désactivées automatiquement si la sortie n'est pas un terminal, ou si la variable NO_COLOR est définie

## Limitations

- Sans nmap ni qemu-guest-agent, les VM ont un champ services vide
- Le scan nmap des VM porte sur le top 200 des ports, modifiable dans la ligne nmap du script

## Licence

MIT, voir le fichier LICENSE. Copyright (c) 2026 mat.


Fait avec ❤️ en France 🇫🇷 avec Mistral AI
