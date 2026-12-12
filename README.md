# Gravar Reunião

Grava reuniões online no Mac **sem bot na chamada e sem custo**: o microfone e o áudio do computador (Google Meet, Zoom, Slack Huddle, qualquer app), transcreve e monta uma página de resumo. Tudo roda **local**: nenhum áudio, texto ou resumo sai do seu Mac.

*English: a free, local, bot-less meeting recorder for macOS. Menu-bar app records microphone + system audio, transcribes with whisper.cpp and summarizes with a local Ollama model. Nothing leaves your Mac. Docs below are in Brazilian Portuguese; the UI is too.*

## Como funciona

1. Ícone de microfone na barra de menu. **Iniciar gravação** → **Parar e salvar**.
2. Grava duas trilhas separadas: o seu microfone ("Eu") e o áudio do computador ("Outros").
3. Ao parar, transcreve com [whisper.cpp](https://github.com/ggml-org/whisper.cpp) e resume com um modelo do [Ollama](https://ollama.com).
4. Abre `resumo.html` com resumo, decisões, tarefas suas, tarefas dos outros, perguntas em aberto e a transcrição completa. O `index.html` lista todas as reuniões, com busca, paginação e tema claro/escuro.

## Requisitos

- macOS 15 ou mais novo (captura de microfone e áudio do sistema pelo ScreenCaptureKit).
- Apple Silicon e 16 GB de RAM ou mais é o recomendado (o modelo de resumo tem ~7 GB).
- [Homebrew](https://brew.sh) e as ferramentas do Xcode (`xcode-select --install`).
- ~10 GB livres para os modelos.

## Instalação

```bash
git clone https://github.com/R0bss/gravar-reuniao.git
cd gravar-reuniao
./instalar.sh   # confere e instala Python, ffmpeg, whisper-cpp, Ollama e os modelos; pergunta antes de cada item
./build.sh      # compila e instala em ~/Reunioes (ou: ./build.sh /outra/pasta)
open ~/Reunioes/"Gravar Reunião.app"
```

`./instalar.sh --verificar` só confere o que falta. O `build.sh` cria um certificado de assinatura **local** ("Gravar Reuniao Local") no seu Chaveiro: com assinatura fixa, o macOS não pede as permissões de novo a cada compilação.

### Permissões (primeiro uso)

Ao abrir, a janela **Permissões** mostra o que falta, com ✓/✗ ao vivo:

- **Microfone**: clique em Permitir.
- **Gravação de tela e áudio do sistema**: em Ajustes, ligue "Gravar Reunião" na lista de cima e clique em **Reiniciar app** (o macOS só vale a permissão num app reaberto).
- Programas necessários (Python, ffmpeg, whisper-cli, modelos, Ollama): cada item traz o botão **Copiar comando**.

O macOS pode pedir para reconfirmar a gravação de tela de tempos em tempos.

## Configurações

Menu do ícone → **Configurações…**: pasta das gravações, idioma da transcrição, modelo do resumo, modelo do Whisper, pasta dos modelos, resumo automático e abrir ao ligar o Mac. O microfone padrão e o de reserva ficam no próprio menu (sem escolha, usa o microfone selecionado no sistema).

Tudo fica em `~/Library/Application Support/GravarReuniao/config.json`. Chaves extras, só pelo arquivo: `idioma_resumo` (padrão `"português do Brasil"`) e `ollama_url`.

## Onde ficam as coisas

```
~/Reunioes/
  Gravar Reunião.app
  index.html                  lista de reuniões
  AAAA-MM-DD_HH-MM-SS/        uma pasta por reunião: mic.mov, sistema.mov, transcrição, resumo.html
  app/                        processar.py, Apagar Reunião.app, gravador.log
```

**Apagar** (na lista) move a pasta para a Lixeira, depois de pedir confirmação. O programa nunca apaga nada por conta própria.

## Aviso importante

Gravar uma conversa pode exigir o consentimento dos participantes, e a regra muda por país, estado e empresa. **Avise quem está na reunião** e confira a política da sua empresa. Em Macs gerenciados (MDM, antivírus) a gravação de tela e áudio pode estar bloqueada por política.

## Problemas comuns

| Sintoma | O que fazer |
|---|---|
| `SCStreamErrorDomain -3801` ou "declined TCCs" | Permissão de tela ausente ou antiga. Rode `tccutil reset ScreenCapture local.gravador-reunioes`, ligue de novo em Ajustes e reinicie o app. |
| Trilha do microfone muda | Escolha o microfone em **Microfone padrão** / **reserva** antes de começar. |
| "Ollama não está rodando" no resumo | Abra o app Ollama (`open -a Ollama`). O áudio já está salvo; rode `python3 ~/Reunioes/app/processar.py <pasta da reunião>`. |
| "Modelo … não instalado" | `ollama pull qwen3.5:9b` (ou o modelo que você escolheu). |
| Mac dormiu | O app mantém o Mac acordado ao gravar, mas não com a tampa fechada em bateria. |

## Licença

MIT. Veja [LICENSE](LICENSE).
