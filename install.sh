#!/bin/bash

# ==============================================================================
#  PALETA DE COLORES Y ESTILOS
# ==============================================================================
BOLD='\033[1m'
DIM='\033[2m'
RED='\033[38;5;196m'
GREEN='\033[38;5;82m'
YELLOW='\033[38;5;220m'
BLUE='\033[38;5;39m'
MAGENTA='\033[38;5;207m'
CYAN='\033[38;5;51m'
WHITE='\033[38;5;255m'
GRAY='\033[38;5;244m'
NC='\033[0m'

# ==============================================================================
#  VARIABLES GLOBALES
# ==============================================================================
V2RAY_VERSION="v5.51.2"
V2RAY_URL="https://github.com/v2fly/v2ray-core/releases/download/${V2RAY_VERSION}/v2ray-linux-arm64-v8a.zip"

INSTALL_DIR="/usr/local/v2ray"
CONFIG_FILE="${INSTALL_DIR}/config.json"
SERVICE_FILE="/etc/systemd/system/v2ray.service"
CERT_DIR="${INSTALL_DIR}/cert"

DOMAIN=""
SERVER_IP=""
PORT="443"
UUID=""
PASSWORD=""
METHOD="aes-256-gcm"

PATH_WS="/"
WS_HOST=""
SERVICE_NAME="grpc"

PROTOCOL=""
TRANSPORT="tcp"
SECURITY="none"
SSL_TYPE="none"

# ==============================================================================
#  FUNCIONES DE INTERFAZ Y UTILIDADES
# ==============================================================================

get_server_ip() {
    if [[ -z "$SERVER_IP" ]]; then
        SERVER_IP=$(curl -4 -fsS --max-time 3 https://ifconfig.me 2>/dev/null || true)
        if [[ -z "$SERVER_IP" ]]; then
            SERVER_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
        fi
        [[ -z "$SERVER_IP" ]] && SERVER_IP="127.0.0.1"
    fi
}

get_service_status_badge() {
    if systemctl is-active --quiet v2ray 2>/dev/null; then
        echo -e "${GREEN}🟢 ACTIVO${NC}"
    elif [[ -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}🔴 DETENIDO${NC}"
    else
        echo -e "${GRAY}⚪ NO CONFIGURADO${NC}"
    fi
}

header() {
    clear 2>/dev/null || true
    get_server_ip
    local status_badge
    status_badge=$(get_service_status_badge)

    echo -e "${BLUE}╭──────────────────────────────────────────────────────────────╮${NC}"
    echo -e "${BLUE}│${NC}   ${BOLD}${CYAN}🚀 V2RAY MANAGER${NC} ${DIM}| ARM64 VPS${NC}                            ${BLUE}│${NC}"
    echo -e "${BLUE}├──────────────────────────────────────────────────────────────┤${NC}"
    echo -e "${BLUE}│${NC}  🌐 IP Servidor: ${WHITE}${SERVER_IP}${NC}"
    echo -e "${BLUE}│${NC}  📊 Estado:      ${status_badge}"
    echo -e "${BLUE}╰──────────────────────────────────────────────────────────────╯${NC}"
    echo
}

pause_screen() {
    echo
    echo -e "${DIM}──────────────────────────────────────────────────────────────${NC}"
    read -r -p "$(echo -e "${YELLOW}Presiona [ENTER] para continuar...${NC}")" _
}

require_root() {
    if [[ "$EUID" -ne 0 ]]; then
        header
        echo -e "${RED}❌ ERROR DE PERMISOS${NC}"
        echo -e "${WHITE}Este script requiere permisos de superusuario (root).${NC}"
        echo -e "Ejecuta: ${CYAN}sudo bash $0${NC}\n"
        exit 1
    fi
}

read_value() {
    local variable="$1"
    local prompt="$2"
    local default_value="$3"
    local value

    read -r -p "$(echo -e "${CYAN}➜ ${NC}${WHITE}${prompt}${NC} ")" value
    [[ -z "$value" ]] && value="$default_value"

    printf -v "$variable" '%s' "$value"
}

read_option() {
    local variable="$1"
    local prompt="$2"
    local value

    while true; do
        read -r -p "$(echo -e "${YELLOW}➜ ${NC}${BOLD}${prompt}${NC}")" value

        if [[ "$value" =~ ^[0-9]+$ ]]; then
            printf -v "$variable" '%s' "$value"
            return 0
        fi

        echo -e "${RED}⚠️  Por favor, ingresa solo un número válido.${NC}"
    done
}

generate_uuid() {
    if [[ -r /proc/sys/kernel/random/uuid ]]; then
        cat /proc/sys/kernel/random/uuid
    elif command -v uuidgen >/dev/null 2>&1; then
        uuidgen
    else
        date +%s%N | sha256sum | cut -c1-32
    fi
}

generate_password() {
    generate_uuid | cut -d'-' -f1
}

encode_base64() {
    if base64 --help 2>/dev/null | grep -q -- "-w"; then
        printf '%s' "$1" | base64 -w 0
    else
        printf '%s' "$1" | base64 | tr -d '\n'
    fi
}

url_encode() {
    python3 - "$1" <<'PY'
import sys
from urllib.parse import quote

print(quote(sys.argv[1], safe="/"), end="")
PY
}

validate_port() {
    [[ "$1" =~ ^[0-9]+$ ]] && (( "$1" >= 1 && "$1" <= 65535 ))
}

is_ip_address() {
    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]
}

# ==============================================================================
#  INSTALACIÓN Y CERTIFICADOS
# ==============================================================================

install_v2ray() {
    header
    echo -e "${CYAN}📦 INSTALACIÓN DE V2RAY CORE (${V2RAY_VERSION})${NC}\n"

    echo -e "${DIM}[1/4] Actualizando paquetes del sistema...${NC}"
    apt-get update -y >/dev/null 2>&1 || return 1

    echo -e "${DIM}[2/4] Instalando dependencias necesarias...${NC}"
    apt-get install -y wget unzip curl openssl certbot python3 >/dev/null 2>&1 || return 1

    mkdir -p "$INSTALL_DIR"
    cd "$INSTALL_DIR" || return 1

    echo -e "${DIM}[3/4] Descargando V2Ray Core ARM64...${NC}"
    if ! wget -q --show-progress "$V2RAY_URL" -O v2ray.zip; then
        echo -e "${RED}❌ Error al descargar el binario de V2Ray.${NC}"
        return 1
    fi

    if ! unzip -o v2ray.zip >/dev/null 2>&1; then
        echo -e "${RED}❌ Error al descomprimir el archivo ZIP.${NC}"
        return 1
    fi

    rm -f v2ray.zip
    chmod +x v2ray v2ctl 2>/dev/null || true

    echo -e "${DIM}[4/4] Creando servicio Systemd...${NC}"
    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=V2Ray Core Service
After=network.target

[Service]
Type=simple
User=root
ExecStart=${INSTALL_DIR}/v2ray run -config ${CONFIG_FILE}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable v2ray >/dev/null 2>&1

    echo -e "\n${GREEN}✔ V2Ray se ha instalado correctamente.${NC}"
}

generate_self_signed() {
    mkdir -p "$CERT_DIR"

    openssl genrsa -out "${CERT_DIR}/key.pem" 2048 >/dev/null 2>&1
    openssl req -new -x509 -days 365 \
        -key "${CERT_DIR}/key.pem" \
        -out "${CERT_DIR}/cert.pem" \
        -subj "/C=US/ST=State/L=City/O=V2Ray/CN=${DOMAIN}" >/dev/null 2>&1

    chmod 600 "${CERT_DIR}/key.pem"
    chmod 644 "${CERT_DIR}/cert.pem"

    if [[ -f "${CERT_DIR}/cert.pem" && -f "${CERT_DIR}/key.pem" ]]; then
        SSL_TYPE="selfsigned"
        echo -e "${GREEN}✔ Certificado Autofirmado generado para: ${WHITE}${DOMAIN}${NC}"
        return 0
    fi

    echo -e "${RED}❌ No se pudo generar el certificado SSL.${NC}"
    return 1
}

install_letsencrypt() {
    echo -e "\n${YELLOW}⚠️  REQUISITOS PREVIOS:${NC}"
    echo -e " 1. Tu dominio ${WHITE}${DOMAIN}${NC} debe apuntar a la IP ${WHITE}${SERVER_IP}${NC}."
    echo -e " 2. El puerto 80 debe estar libre para la validación.\n"

    read -r -p "$(echo -e "${CYAN}¿Deseas continuar? (s/n): ${NC}")" answer
    [[ ! "$answer" =~ ^[Ss]$ ]] && return 1

    if ! certbot certonly --standalone -d "$DOMAIN" --non-interactive --agree-tos --register-unsafely-without-email; then
        return 1
    fi

    if [[ ! -f "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" ]]; then
        return 1
    fi

    mkdir -p "$CERT_DIR"
    cp "/etc/letsencrypt/live/${DOMAIN}/fullchain.pem" "${CERT_DIR}/cert.pem"
    cp "/etc/letsencrypt/live/${DOMAIN}/privkey.pem" "${CERT_DIR}/key.pem"

    chmod 600 "${CERT_DIR}/key.pem"
    chmod 644 "${CERT_DIR}/cert.pem"

    SSL_TYPE="letsencrypt"
    echo -e "${GREEN}✔ Certificado Valido de Let's Encrypt obtenido con éxito.${NC}"
}

setup_tls() {
    header
    echo -e "${BOLD}${WHITE}🔒 CERTIFICADO Y SEGURIDAD SSL/TLS${NC}\n"
    echo -e " ${YELLOW}1.${NC} ${WHITE}Let's Encrypt${NC}  ${GRAY}(Recomendado - Certificado válido real)${NC}"
    echo -e " ${YELLOW}2.${NC} ${WHITE}Autofirmado${NC}    ${GRAY}(Rápido - Requiere activar 'Allow Insecure' en el cliente)${NC}\n"

    read_option tls_option "Selecciona un tipo de certificado [1-2]: "

    case "$tls_option" in
        1)
            if is_ip_address "$DOMAIN"; then
                echo -e "${YELLOW}⚠️  Let's Encrypt no permite direcciones IP directas.${NC}"
                echo -e "${DIM}Cambiando a certificado Autofirmado...${NC}"
                generate_self_signed
            elif ! install_letsencrypt; then
                echo -e "${YELLOW}⚠️  Falló Let's Encrypt. Generando certificado Autofirmado de respaldo...${NC}"
                generate_self_signed
            fi
            ;;
        2|*)
            generate_self_signed
            ;;
    esac
}

# ==============================================================================
#  CONFIGURACIÓN DE PROTOCOLOS
# ==============================================================================

ask_basic_config() {
    echo -e "\n${BOLD}${WHITE}📝 DATOS BÁSICOS DE CONEXIÓN${NC}\n"

    read_value DOMAIN "Dominio o IP del Servidor [${SERVER_IP}]:" "$SERVER_IP"
    read_value PORT "Puerto de escucha [443]:" "443"

    while ! validate_port "$PORT"; do
        echo -e "${RED}❌ Puerto inválido. Elige un rango entre 1 y 65535.${NC}"
        read_value PORT "Puerto de escucha [443]:" "443"
    done
}

select_protocol() {
    header
    echo -e "${BOLD}${WHITE}🌐 SELECCIONA EL PROTOCOLO A CONFIGURAR${NC}\n"
    echo -e " ${YELLOW}1.${NC} ${WHITE}VLESS${NC}        ${GRAY}(Recomendado: Moderno, ligero y muy rápido)${NC}"
    echo -e " ${YELLOW}2.${NC} ${WHITE}VMess${NC}        ${GRAY}(Estándar: Excelente compatibilidad global)${NC}"
    echo -e " ${YELLOW}3.${NC} ${WHITE}Trojan${NC}       ${GRAY}(Especial: Camuflaje de tráfico como HTTPS)${NC}"
    echo -e " ${YELLOW}4.${NC} ${WHITE}Shadowsocks${NC}  ${GRAY}(Clásico: Cifrado simple y directo)${NC}"
    echo -e " ${YELLOW}5.${NC} ${WHITE}SOCKS5${NC}       ${GRAY}(Proxy básico: Sin cifrado pesado)${NC}"
    echo -e " ${YELLOW}6.${NC} ${RED}<< Cancelar y regresar${NC}\n"

    read_option protocol_option "Opción elegida [1-6]: "

    case "$protocol_option" in
        1) PROTOCOL="vless" ;;
        2) PROTOCOL="vmess" ;;
        3) PROTOCOL="trojan" ;;
        4) PROTOCOL="shadowsocks" ;;
        5) PROTOCOL="socks" ;;
        6) return 1 ;;
        *) echo -e "${RED}❌ Opción no válida.${NC}"; return 1 ;;
    esac

    return 0
}

select_transport() {
    header
    echo -e "${BOLD}${WHITE}🛠️  MODO DE TRANSPORTE Y CIFRADO PARA (${PROTOCOL^^})${NC}\n"
    echo -e " ${YELLOW}1.${NC} ${WHITE}TCP Directo${NC}        ${GRAY}(Sin cifrado SSL - Conexión directa)${NC}"
    echo -e " ${YELLOW}2.${NC} ${WHITE}TCP + TLS${NC}          ${GRAY}(Cifrado SSL estándar)${NC}"
    echo -e " ${YELLOW}3.${NC} ${WHITE}WebSocket (WS)${NC}     ${GRAY}(Ideal para pasar a través de CDN/Cloudflare)${NC}"
    echo -e " ${YELLOW}4.${NC} ${WHITE}WebSocket + TLS${NC}   ${GRAY}(Máxima compatibilidad CDN con HTTPS)${NC}"
    echo -e " ${YELLOW}5.${NC} ${WHITE}gRPC${NC}               ${GRAY}(Baja latencia y evasión avanzada)${NC}"
    echo -e " ${YELLOW}6.${NC} ${WHITE}gRPC + TLS${NC}         ${GRAY}(Recomendado para conexiones bloqueadas)${NC}\n"

    read_option transport_option "Selecciona el transporte [1-6]: "

    case "$transport_option" in
        1) TRANSPORT="tcp"; SECURITY="none" ;;
        2) TRANSPORT="tcp"; SECURITY="tls" ;;
        3) TRANSPORT="ws";  SECURITY="none" ;;
        4) TRANSPORT="ws";  SECURITY="tls" ;;
        5) TRANSPORT="grpc"; SECURITY="none" ;;
        6) TRANSPORT="grpc"; SECURITY="tls" ;;
        *) TRANSPORT="tcp"; SECURITY="none" ;;
    esac

    if [[ "$TRANSPORT" == "ws" ]]; then
        echo
        read_value PATH_WS "Ruta WebSocket [/ray]:" "/ray"
        [[ "$PATH_WS" != /* ]] && PATH_WS="/${PATH_WS}"

        read_value WS_HOST "Dominio Host WS [${DOMAIN}]:" "$DOMAIN"
    else
        PATH_WS="/"
        WS_HOST=""
    fi

    if [[ "$TRANSPORT" == "grpc" ]]; then
        echo
        read_value SERVICE_NAME "Service Name gRPC [grpc]:" "grpc"
    else
        SERVICE_NAME="grpc"
    fi

    if [[ "$SECURITY" == "tls" ]]; then
        setup_tls
    else
        SSL_TYPE="none"
    fi
}

write_base_config() {
    cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${PORT},
      "protocol": "${PROTOCOL}",
      "settings": {},
      "streamSettings": {
        "network": "${TRANSPORT}",
        "security": "${SECURITY}"
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "settings": {}
    }
  ]
}
EOF
}

add_client_settings() {
    python3 - "$CONFIG_FILE" "$PROTOCOL" "$UUID" "$PASSWORD" <<'PY'
import json, sys

config_file, protocol, uuid, password = sys.argv[1:5]

with open(config_file, encoding="utf-8") as file:
    config = json.load(file)

settings = config["inbounds"][0]["settings"]

if protocol in ("vmess", "vless"):
    settings["clients"] = [{"id": uuid}]
    settings["decryption"] = "none"

if protocol == "trojan":
    settings["clients"] = [{"password": password}]

if protocol == "socks":
    settings["auth"] = "noauth"
    settings["udp"] = True

with open(config_file, "w", encoding="utf-8") as file:
    json.dump(config, file, indent=2)
PY
}

add_stream_settings() {
    python3 - "$CONFIG_FILE" "$TRANSPORT" "$SECURITY" "$PATH_WS" "$WS_HOST" "$SERVICE_NAME" "$CERT_DIR" <<'PY'
import json, sys

config_file, transport, security, path_ws, ws_host, service_name, cert_dir = sys.argv[1:8]

with open(config_file, encoding="utf-8") as file:
    config = json.load(file)

stream = config["inbounds"][0]["streamSettings"]

if transport == "ws":
    stream["wsSettings"] = {
        "path": path_ws,
        "headers": {"Host": ws_host}
    }

if transport == "grpc":
    stream["grpcSettings"] = {
        "serviceName": service_name
    }

if security == "tls":
    stream["tlsSettings"] = {
        "serverName": ws_host if transport == "ws" else "",
        "certificates": [
            {
                "certificateFile": f"{cert_dir}/cert.pem",
                "keyFile": f"{cert_dir}/key.pem"
            }
        ]
    }

with open(config_file, "w", encoding="utf-8") as file:
    json.dump(config, file, indent=2)
PY
}

generate_config() {
    mkdir -p "$INSTALL_DIR"

    if [[ "$PROTOCOL" == "shadowsocks" ]]; then
        cat > "$CONFIG_FILE" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${PORT},
      "protocol": "shadowsocks",
      "settings": {
        "method": "${METHOD}",
        "password": "${PASSWORD}",
        "network": "tcp,udp"
      }
    }
  ],
  "outbounds": [
    {
      "protocol": "freedom",
      "settings": {}
    }
  ]
}
EOF
        return 0
    fi

    if [[ "$PROTOCOL" == "socks" ]]; then
        TRANSPORT="tcp"
        SECURITY="none"
        write_base_config
        add_client_settings
        return 0
    fi

    write_base_config
    add_client_settings
    add_stream_settings
}

generate_link() {
    local link
    local encoded_path encoded_host encoded_service tls_value="" vmess_json params=""

    case "$PROTOCOL" in
        vmess)
            [[ "$SECURITY" == "tls" ]] && tls_value="tls"
            vmess_json="{\"v\":\"2\",\"ps\":\"VMess-${DOMAIN}\",\"add\":\"${DOMAIN}\",\"port\":\"${PORT}\",\"id\":\"${UUID}\",\"aid\":\"0\",\"scy\":\"auto\",\"net\":\"${TRANSPORT}\",\"type\":\"none\",\"host\":\"${WS_HOST}\",\"path\":\"${PATH_WS}\",\"tls\":\"${tls_value}\",\"sni\":\"${DOMAIN}\",\"serviceName\":\"${SERVICE_NAME}\"}"
            link="vmess://$(encode_base64 "$vmess_json")"
            ;;

        vless)
            params="encryption=none"
            if [[ "$TRANSPORT" == "ws" ]]; then
                encoded_path=$(url_encode "$PATH_WS")
                encoded_host=$(url_encode "$WS_HOST")
                params="${params}&type=ws&path=${encoded_path}&host=${encoded_host}"
            elif [[ "$TRANSPORT" == "grpc" ]]; then
                encoded_service=$(url_encode "$SERVICE_NAME")
                params="${params}&type=grpc&serviceName=${encoded_service}"
            else
                params="${params}&type=tcp"
            fi

            if [[ "$SECURITY" == "tls" ]]; then
                params="${params}&security=tls&sni=$(url_encode "$DOMAIN")"
                [[ "$SSL_TYPE" == "selfsigned" ]] && params="${params}&allowInsecure=1"
            fi

            link="vless://${UUID}@${DOMAIN}:${PORT}?${params}#VLESS-${DOMAIN}"
            ;;

        trojan)
            if [[ "$TRANSPORT" == "ws" ]]; then
                encoded_path=$(url_encode "$PATH_WS")
                encoded_host=$(url_encode "$WS_HOST")
                params="type=ws&path=${encoded_path}&host=${encoded_host}"
            elif [[ "$TRANSPORT" == "grpc" ]]; then
                encoded_service=$(url_encode "$SERVICE_NAME")
                params="type=grpc&serviceName=${encoded_service}"
            else
                params="type=tcp"
            fi

            if [[ "$SECURITY" == "tls" ]]; then
                params="${params}&security=tls&sni=$(url_encode "$DOMAIN")"
                [[ "$SSL_TYPE" == "selfsigned" ]] && params="${params}&allowInsecure=1"
            fi

            link="trojan://${PASSWORD}@${DOMAIN}:${PORT}?${params}#Trojan-${DOMAIN}"
            ;;

        shadowsocks)
            local ss_data="${METHOD}:${PASSWORD}@${DOMAIN}:${PORT}"
            link="ss://$(encode_base64 "$ss_data")#SS-${DOMAIN}"
            ;;

        socks)
            link="socks5://${DOMAIN}:${PORT}#SOCKS5-${DOMAIN}"
            ;;
    esac

    printf '%s\n' "$link"
}

validate_config() {
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}❌ El archivo config.json no existe.${NC}"
        return 1
    fi

    if ! "${INSTALL_DIR}/v2ray" test -config "$CONFIG_FILE" >/dev/null 2>&1; then
        echo -e "${RED}❌ La estructura de la configuración contiene errores.${NC}"
        return 1
    fi

    echo -e "${GREEN}✔ Estructura de configuración validada correctamente.${NC}"
}

restart_service() {
    systemctl daemon-reload

    if ! systemctl restart v2ray; then
        echo -e "${RED}❌ Error al reiniciar el servicio V2Ray.${NC}"
        journalctl -u v2ray -n 15 --no-pager
        return 1
    fi

    sleep 1.5

    if systemctl is-active --quiet v2ray; then
        echo -e "${GREEN}✔ V2Ray está activo escuchando en el puerto ${PORT}.${NC}"
        return 0
    fi

    echo -e "${RED}❌ El servicio intentó iniciar pero no está activo.${NC}"
    journalctl -u v2ray -n 15 --no-pager
    return 1
}

show_connection_data() {
    local link="$1"

    echo -e "\n${BLUE}╭──────────────────────────────────────────────────────────────╮${NC}"
    echo -e "${BLUE}│${NC}               ${BOLD}${GREEN}✅ CONFIGURACIÓN GENERADA EXITOSAMENTE${NC}         ${BLUE}│${NC}"
    echo -e "${BLUE}╰──────────────────────────────────────────────────────────────╯${NC}\n"

    echo -e "${BOLD}${WHITE}📋 DETALLES DEL PROTOCOLO:${NC}"
    echo -e "  ${CYAN}• Protocolo:${NC}       ${WHITE}${PROTOCOL^^}${NC}"
    echo -e "  ${CYAN}• Servidor / IP:${NC}   ${WHITE}${DOMAIN}${NC}"
    echo -e "  ${CYAN}• Puerto:${NC}          ${WHITE}${PORT}${NC}"

    if [[ "$PROTOCOL" != "shadowsocks" && "$PROTOCOL" != "socks" ]]; then
        echo -e "  ${CYAN}• Transporte:${NC}      ${WHITE}${TRANSPORT}${NC}"
        echo -e "  ${CYAN}• Cifrado TLS:${NC}     ${WHITE}${SECURITY}${NC}"
    fi

    if [[ "$PROTOCOL" == "vmess" || "$PROTOCOL" == "vless" ]]; then
        echo -e "  ${CYAN}• UUID:${NC}            ${YELLOW}${UUID}${NC}"
    fi

    if [[ "$PROTOCOL" == "trojan" ]]; then
        echo -e "  ${CYAN}• Password:${NC}        ${YELLOW}${PASSWORD}${NC}"
    fi

    if [[ "$PROTOCOL" == "shadowsocks" ]]; then
        echo -e "  ${CYAN}• Método Cifrado:${NC}  ${WHITE}${METHOD}${NC}"
        echo -e "  ${CYAN}• Password:${NC}        ${YELLOW}${PASSWORD}${NC}"
    fi

    if [[ "$TRANSPORT" == "ws" ]]; then
        echo -e "  ${CYAN}• Path WS:${NC}         ${WHITE}${PATH_WS}${NC}"
        echo -e "  ${CYAN}• Host WS:${NC}         ${WHITE}${WS_HOST}${NC}"
    fi

    if [[ "$TRANSPORT" == "grpc" ]]; then
        echo -e "  ${CYAN}• Service Name:${NC}    ${WHITE}${SERVICE_NAME}${NC}"
    fi

    if [[ "$SECURITY" == "tls" ]]; then
        echo -e "  ${CYAN}• Tipo Certificado:${NC} ${WHITE}${SSL_TYPE}${NC}"
        if [[ "$SSL_TYPE" == "selfsigned" ]]; then
            echo -e "\n  ${YELLOW}⚠️  Aviso: Activa 'Allow Insecure' o 'Permitir Inseguro' en tu app cliente.${NC}"
        fi
    fi

    echo -e "\n${BOLD}${WHITE}🔗 ENLACE DE IMPORTACIÓN DIRECTA (COPIAR Y PEGAR):${NC}"
    echo -e "${GREEN}${link}${NC}"
}

configure_protocol() {
    select_protocol || return

    ask_basic_config

    case "$PROTOCOL" in
        vmess|vless)
            UUID=$(generate_uuid)
            select_transport
            ;;

        trojan)
            read_value PASSWORD "Contraseña Trojan [aleatoria]:" "$(generate_password)"
            select_transport
            ;;

        shadowsocks)
            read_value PASSWORD "Contraseña Shadowsocks [aleatoria]:" "$(generate_password)"
            read_value METHOD "Método de cifrado [aes-256-gcm]:" "aes-256-gcm"
            TRANSPORT="tcp"
            SECURITY="none"
            ;;

        socks)
            TRANSPORT="tcp"
            SECURITY="none"
            ;;
    esac

    generate_config

    if ! validate_config; then
        return 1
    fi

    local link
    link=$(generate_link)

    if ! restart_service; then
        return 1
    fi

    show_connection_data "$link"
}

# ==============================================================================
#  ACCIONES DE SERVICIO Y MENÚ PRINCIPAL
# ==============================================================================

edit_config() {
    header
    if [[ ! -f "$CONFIG_FILE" ]]; then
        echo -e "${RED}❌ No existe ningún archivo de configuración.${NC}"
        return
    fi

    echo -e "${CYAN}✍️  Editando ${CONFIG_FILE}...${NC}\n"
    if command -v nano >/dev/null 2>&1; then
        nano "$CONFIG_FILE"
    else
        vi "$CONFIG_FILE"
    fi
}

start_v2ray() {
    header
    echo -e "${CYAN}▶️  Iniciando V2Ray...${NC}\n"
    systemctl start v2ray
    systemctl status v2ray --no-pager
}

stop_v2ray() {
    header
    echo -e "${CYAN}⏹️  Deteniendo V2Ray...${NC}\n"
    systemctl stop v2ray
    echo -e "${GREEN}✔ El servicio V2Ray se ha detenido.${NC}"
}

restart_v2ray() {
    header
    echo -e "${CYAN}🔄 Reiniciando V2Ray...${NC}\n"
    systemctl restart v2ray
    systemctl status v2ray --no-pager
}

status_v2ray() {
    header
    echo -e "${CYAN}📊 ESTADO DEL SERVICIO SYSTEMD${NC}\n"
    systemctl status v2ray --no-pager
}

logs_v2ray() {
    header
    echo -e "${CYAN}📜 REGISTROS EN TIEMPO REAL (Presiona CTRL+C para salir)${NC}\n"
    journalctl -u v2ray -f -n 20
}

uninstall_v2ray() {
    header
    echo -e "${RED}⚠️  DESINSTALACIÓN COMPLETA DE V2RAY${NC}\n"
    read -r -p "$(echo -e "${YELLOW}¿Estás seguro de eliminar V2Ray y sus configuraciones? (s/n): ${NC}")" answer
    [[ ! "$answer" =~ ^[Ss]$ ]] && return

    systemctl stop v2ray 2>/dev/null || true
    systemctl disable v2ray 2>/dev/null || true
    rm -rf "$INSTALL_DIR"
    rm -f "$SERVICE_FILE"
    systemctl daemon-reload

    echo -e "\n${GREEN}✔ V2Ray ha sido completamente removido del sistema.${NC}"
}

show_main_menu() {
    header

    echo -e "${BOLD}${WHITE}🚀 CONFIGURACIÓN DE RED${NC}"
    echo -e " ${YELLOW}1.${NC} ${WHITE}Configurar Nuevo Protocolo${NC}  ${GRAY}(VLESS, VMess, Trojan, SS, SOCKS5)${NC}"
    echo -e " ${YELLOW}2.${NC} ${WHITE}Editar Configuración JSON${NC}   ${GRAY}(Abrir con editor de texto)${NC}"
    echo
    echo -e "${BOLD}${WHITE}⚙️  GESTIÓN DEL SERVICIO${NC}"
    echo -e " ${YELLOW}3.${NC} ${GREEN}Iniciar V2Ray${NC}"
    echo -e " ${YELLOW}4.${NC} ${RED}Detener V2Ray${NC}"
    echo -e " ${YELLOW}5.${NC} ${CYAN}Reiniciar V2Ray${NC}"
    echo -e " ${YELLOW}6.${NC} ${WHITE}Ver Estado Detallado${NC}"
    echo
    echo -e "${BOLD}${WHITE}🔧 MANTENIMIENTO Y SALIDA${NC}"
    echo -e " ${YELLOW}7.${NC} ${WHITE}Ver Logs en Tiempo Real${NC}"
    echo -e " ${YELLOW}8.${NC} ${RED}Desinstalar V2Ray completamente${NC}"
    echo -e " ${YELLOW}9.${NC} ${WHITE}Salir del Script${NC}"
    echo
    echo -e "${BLUE}──────────────────────────────────────────────────────────────${NC}"
}

main() {
    require_root

    if [[ ! -x "${INSTALL_DIR}/v2ray" ]]; then
        header
        echo -e "${YELLOW}⚠️  V2Ray no está instalado en tu sistema.${NC}\n"
        read -r -p "$(echo -e "${CYAN}¿Deseas instalar V2Ray Core ahora? (s/n): ${NC}")" answer

        if [[ "$answer" =~ ^[Ss]$ ]]; then
            install_v2ray || exit 1
            pause_screen
        else
            echo -e "${RED}Operación cancelada.${NC}"
            exit 0
        fi
    fi

    while true; do
        show_main_menu
        read_option main_option "Selecciona una opción [1-9]: "

        case "$main_option" in
            1) configure_protocol; pause_screen ;;
            2) edit_config; pause_screen ;;
            3) start_v2ray; pause_screen ;;
            4) stop_v2ray; pause_screen ;;
            5) restart_v2ray; pause_screen ;;
            6) status_v2ray; pause_screen ;;
            7) logs_v2ray ;;
            8) uninstall_v2ray; pause_screen ;;
            9)
                echo -e "\n${GREEN}👋 ¡Hasta luego! Gracias por usar V2Ray Manager.${NC}\n"
                exit 0
                ;;
            *)
                echo -e "${RED}❌ Opción no válida.${NC}"
                sleep 1
                ;;
        esac
    done
}

main
