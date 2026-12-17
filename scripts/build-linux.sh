#!/usr/bin/env bash
# Monta e empacota a tradução PT-BR de Database Detective para Linux nativo (x86_64).
#
# Uso:
#   ./scripts/build-linux.sh
#   ./scripts/build-linux.sh --game-dir "/caminho/para/Database Detective"
#   ./scripts/build-linux.sh --game-dir "/caminho/para/Database Detective" --install
#
# Requisitos: bash, curl, unzip, tar, sed, dotnet (SDK)

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE_DIR="$ROOT_DIR/.cache"
DIST_DIR="$ROOT_DIR/dist"
STAGE_DIR="$DIST_DIR/linux-x64"

BEPINEX_VERSION="5.4.23.5"
XUAT_VERSION="5.6.1"

BEPINEX_ZIP="BepInEx_linux_x64_${BEPINEX_VERSION}.zip"
BEPINEX_URL="https://github.com/BepInEx/BepInEx/releases/download/v${BEPINEX_VERSION}/${BEPINEX_ZIP}"

XUAT_ZIP="XUnity.AutoTranslator-BepInEx-${XUAT_VERSION}.zip"
XUAT_URL="https://github.com/bbepis/XUnity.AutoTranslator/releases/download/v${XUAT_VERSION}/${XUAT_ZIP}"

FONT_FILE="PixelifySans-Regular.ttf"
FONT_URL="https://raw.githubusercontent.com/eifetx/Pixelify-Sans/main/fonts/ttf/${FONT_FILE}"

GAME_DIR="${GAME_DIR:-}"
VERSION="${VERSION:-}"
DO_INSTALL=0

usage() {
    cat <<EOF
Uso: $(basename "$0") [opções]

Opções:
  --game-dir <caminho>  Pasta da instalação do jogo (contendo copOS.x86_64 e copOS_Data/)
  --version <versão>    Versão para o nome do pacote (padrão: tag Git atual ou v0.3)
  --install             Copia o build gerado diretamente para a pasta do jogo ao final
  -h, --help            Mostra esta ajuda

Variáveis de ambiente aceitas:
  GAME_DIR, VERSION
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --game-dir)
            GAME_DIR="${2:-}"
            shift 2
            ;;
        --version)
            VERSION="${2:-}"
            shift 2
            ;;
        --install)
            DO_INSTALL=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Erro: argumento desconhecido: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

# Verificar dependências de CLI
for cmd in curl unzip tar dotnet sed; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Erro: comando obrigatório não encontrado: $cmd" >&2
        exit 1
    fi
done

# Detectar automaticamente a pasta do jogo se --game-dir não foi passado
detect_game_dir() {
    local candidates=(
        "$HOME/.local/share/Steam/steamapps/common/Database Detective"
        "$HOME/.steam/steam/steamapps/common/Database Detective"
        "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/common/Database Detective"
    )

    local vdf
    for vdf in \
        "$HOME/.local/share/Steam/steamapps/libraryfolders.vdf" \
        "$HOME/.steam/steam/steamapps/libraryfolders.vdf" \
        "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps/libraryfolders.vdf"; do
        if [[ -f "$vdf" ]]; then
            while IFS= read -r lib_path; do
                [[ -n "$lib_path" ]] && candidates+=("$lib_path/steamapps/common/Database Detective")
            done < <(sed -n 's/^[[:space:]]*"path"[[:space:]]*"\([^"]*\)".*/\1/p' "$vdf")
        fi
    done

    local dir
    for dir in "${candidates[@]}"; do
        if [[ -d "$dir/copOS_Data/Managed" ]]; then
            printf '%s\n' "$dir"
            return 0
        fi
    done
    return 1
}

if [[ -z "$GAME_DIR" ]]; then
    if GAME_DIR="$(detect_game_dir)"; then
        echo "[INFO] Jogo detectado automaticamente: $GAME_DIR"
    else
        echo "Erro: pasta do jogo não encontrada. Informe com --game-dir \"/caminho/para/Database Detective\"" >&2
        exit 1
    fi
fi

if [[ ! -d "$GAME_DIR/copOS_Data/Managed" ]]; then
    echo "Erro: copOS_Data/Managed não encontrado em: $GAME_DIR" >&2
    exit 1
fi

if [[ ! -f "$GAME_DIR/copOS.x86_64" ]]; then
    echo "[AVISO] copOS.x86_64 não encontrado em $GAME_DIR (verifique se a build nativa Linux está instalada)." >&2
fi

if [[ -z "$VERSION" ]]; then
    VERSION="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null || echo "v0.3")"
fi

download_cached() {
    local url="$1"
    local dest="$2"
    if [[ -s "$dest" ]]; then
        echo "[CACHE] Usando $(basename "$dest")"
        return 0
    fi
    echo "[DOWNLOAD] $(basename "$dest")..."
    local tmp="${dest}.part"
    curl -fsSL "$url" -o "$tmp"
    mv "$tmp" "$dest"
}

mkdir -p "$CACHE_DIR"
download_cached "$BEPINEX_URL" "$CACHE_DIR/$BEPINEX_ZIP"
download_cached "$XUAT_URL" "$CACHE_DIR/$XUAT_ZIP"
download_cached "$FONT_URL" "$CACHE_DIR/$FONT_FILE"

echo "[STAGE] Preparando $STAGE_DIR..."
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"

# 1. Extrair BepInEx Linux e XUnity.AutoTranslator
unzip -q -o "$CACHE_DIR/$BEPINEX_ZIP" -d "$STAGE_DIR"
unzip -q -o "$CACHE_DIR/$XUAT_ZIP" -d "$STAGE_DIR"

# 2. Configurar run_bepinex.sh para copOS.x86_64
if ! grep -q '^executable_name=""' "$STAGE_DIR/run_bepinex.sh"; then
    echo "Erro: padrão executable_name=\"\" não encontrado em run_bepinex.sh" >&2
    exit 1
fi
sed -i 's/^executable_name=""/executable_name="copOS.x86_64"/' "$STAGE_DIR/run_bepinex.sh"
chmod +x "$STAGE_DIR/run_bepinex.sh"

# 3. Compilar o plugin C# usando as DLLs do jogo + BepInEx do staging
PLUGIN_DIR="$STAGE_DIR/BepInEx/plugins/DatabaseDetective-PTBR"
mkdir -p "$PLUGIN_DIR"

echo "[BUILD] Compilando DatabaseDetective.PTBR.Font.dll..."
dotnet build "$ROOT_DIR/src/plugin/PtbrFont.csproj" \
    -c Release \
    -p:GameDir="$GAME_DIR" \
    -p:Core="$STAGE_DIR/BepInEx/core" \
    --nologo

BUILT_DLL="$ROOT_DIR/src/plugin/bin/Release/DatabaseDetective.PTBR.Font.dll"
if [[ ! -f "$BUILT_DLL" ]]; then
    echo "Erro: DLL compilada não encontrada em $BUILT_DLL" >&2
    exit 1
fi
cp "$BUILT_DLL" "$PLUGIN_DIR/DatabaseDetective.PTBR.Font.dll"
cp "$CACHE_DIR/$FONT_FILE" "$PLUGIN_DIR/PixelifySans.ttf"
cp "$ROOT_DIR/LICENSE" "$PLUGIN_DIR/LICENSE"
cp "$ROOT_DIR/NOTICE.md" "$PLUGIN_DIR/NOTICE.md"

# 4. Instalar configurações (BepInEx.cfg + AutoTranslatorConfig.ini com caminhos POSIX '/')
CONFIG_DIR="$STAGE_DIR/BepInEx/config"
mkdir -p "$CONFIG_DIR"
cp "$ROOT_DIR/config/BepInEx.cfg" "$CONFIG_DIR/BepInEx.cfg"

# Remove eventual BOM UTF-8 e converte '\' -> '/' apenas nas 7 chaves de caminho
# (preserva escapes como IgnoreTextStartingWith=\u180e;).
sed \
    -e '1s/^\xEF\xBB\xBF//' \
    -e '/^\(Directory\|OutputFile\|SubstitutionFile\|PreprocessorsFile\|PostprocessorsFile\|TextureDirectory\|PreferredStoragePath\)=/s|\\|/|g' \
    "$ROOT_DIR/config/AutoTranslatorConfig.ini" > "$CONFIG_DIR/AutoTranslatorConfig.ini"

if grep -E '^(Directory|OutputFile|SubstitutionFile|PreprocessorsFile|PostprocessorsFile|TextureDirectory|PreferredStoragePath)=.*\\' "$CONFIG_DIR/AutoTranslatorConfig.ini" >/dev/null; then
    echo "Erro: ainda restaram contrabarras nas chaves de caminho de AutoTranslatorConfig.ini" >&2
    exit 1
fi

# 5. Copiar dicionários de tradução (respeitando case exato: Translation/pt/Text)
TRANS_DIR="$STAGE_DIR/BepInEx/Translation/pt/Text"
mkdir -p "$TRANS_DIR"
cp "$ROOT_DIR/translations/"*.txt "$TRANS_DIR/"
# Em modo offline (Endpoint vazio), o XUnity não gera este arquivo sozinho,
# mas ReloadTranslations()/ALT+R falha com FileNotFoundException se ele não existir.
: > "$TRANS_DIR/_AutoGeneratedTranslations.txt"

# 6. Empacotar em .tar.gz (preserva permissão +x de run_bepinex.sh)
ARCHIVE_NAME="DatabaseDetective-PTBR-${VERSION}-linux-x64.tar.gz"
ARCHIVE_PATH="$DIST_DIR/$ARCHIVE_NAME"
echo "[PACK] Gerando $ARCHIVE_PATH..."
tar -czf "$ARCHIVE_PATH" -C "$STAGE_DIR" .

echo ""
echo "[OK] Build Linux concluído com sucesso!"
echo "     Staging : $STAGE_DIR"
echo "     Pacote  : $ARCHIVE_PATH"

if [[ "$DO_INSTALL" -eq 1 ]]; then
    echo ""
    echo "[INSTALL] Instalando em: $GAME_DIR"
    cp -a "$STAGE_DIR/." "$GAME_DIR/"
    chmod +x "$GAME_DIR/run_bepinex.sh"
    echo "[OK] Arquivos copiados para a pasta do jogo."
    echo ""
    echo "Para rodar pela Steam (Propriedades -> Geral -> Opções de Inicialização):"
    echo "  ./run_bepinex.sh %command%"
    echo "Ou, se necessário com caminho absoluto:"
    echo "  \"$GAME_DIR/run_bepinex.sh\" %command%"
fi
