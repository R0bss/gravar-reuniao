#!/bin/bash
# Instala o que o Gravar Reunião usa para transcrever e resumir. Tudo de fontes oficiais, e pergunta antes de cada item.
# Uso: ./instalar.sh [--sim]   (--sim responde sim a tudo)   |   ./instalar.sh --verificar   (só confere, não instala)
set -uo pipefail
MODELOS="$HOME/.cache/whisper.cpp"
WHISPER="ggml-large-v3-turbo.bin"
RESUMO="qwen3.5:9b"
SIM=0; VERIFICAR=0
for a in "$@"; do [ "$a" = --sim ] && SIM=1; [ "$a" = --verificar ] && VERIFICAR=1; done

pergunta() { # texto
  [ "$VERIFICAR" = 1 ] && return 1
  [ "$SIM" = 1 ] && return 0
  read -r -p "$1 [s/N] " r; [ "$r" = s ] || [ "$r" = S ]
}
tem() { command -v "$1" >/dev/null 2>&1 || [ -x "/opt/homebrew/bin/$1" ] || [ -x "/usr/local/bin/$1" ]; }
faltou=0
conferir() { # nome, ok(0/1), texto da instalação, comando
  if [ "$2" = 0 ]; then echo "✓ $1"; return; fi
  echo "✗ $1"
  faltou=1
  pergunta "  Instalar ($3)?" && eval "$4" || true
}

if ! tem brew; then
  echo "✗ Homebrew não encontrado. Instale pelo site oficial (https://brew.sh) e rode de novo."; exit 1
fi
eval "$({ /opt/homebrew/bin/brew shellenv || /usr/local/bin/brew shellenv; } 2>/dev/null)"

conferir "Python 3" "$(tem python3 && echo 0 || echo 1)" "brew install python" "brew install python"
conferir "ffmpeg" "$(tem ffmpeg && echo 0 || echo 1)" "brew install ffmpeg" "brew install ffmpeg"
conferir "whisper-cli" "$(tem whisper-cli && echo 0 || echo 1)" "brew install whisper-cpp" "brew install whisper-cpp"
conferir "Ollama" "$({ tem ollama || [ -d /Applications/Ollama.app ]; } && echo 0 || echo 1)" "brew install ollama" "brew install ollama"
conferir "Modelo do Whisper ($WHISPER, ~1,6 GB)" "$([ -f "$MODELOS/$WHISPER" ] && echo 0 || echo 1)" "baixa de huggingface.co/ggerganov/whisper.cpp" \
  "mkdir -p '$MODELOS' && curl -L -o '$MODELOS/$WHISPER' https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$WHISPER"
conferir "Modelo de silêncio (VAD, ~1 MB)" "$([ -f "$MODELOS/ggml-silero-v5.1.2.bin" ] && echo 0 || echo 1)" "baixa de huggingface.co/ggml-org/whisper-vad" \
  "mkdir -p '$MODELOS' && curl -L -o '$MODELOS/ggml-silero-v5.1.2.bin' https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin"

# o modelo do resumo só dá para baixar com o Ollama aberto
if curl -s -m 2 http://127.0.0.1:11434/api/tags >/dev/null 2>&1; then
  conferir "Modelo do resumo ($RESUMO, ~7 GB)" "$(grep -q "^$RESUMO" <<< "$(ollama list 2>/dev/null)" && echo 0 || echo 1)" "ollama pull $RESUMO" "ollama pull $RESUMO"
else
  echo "✗ Ollama não está rodando: abra o app Ollama (ou rode: ollama serve) e execute este script de novo para baixar o modelo do resumo."
  faltou=1
fi

[ "$faltou" = 0 ] && echo "Tudo certo." || echo "Ainda falta algo (veja os ✗ acima)."
exit $faltou
