#!/opt/homebrew/bin/python3
"""Transcreve as duas trilhas de uma reunião e monta resumo.html. Tudo local. Não apaga nada."""
import html
import json
import os
import shutil
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path



def lerconfig():
    try:
        return json.loads((Path.home() / "Library/Application Support/GravarReuniao/config.json").read_text())
    except (OSError, ValueError):
        return {}


CFG = lerconfig()  # editado pela janela Configurações do app
MODELOS = Path(CFG.get("pasta_modelos") or "~/.cache/whisper.cpp").expanduser()
MODELO_WHISPER = CFG.get("modelo_whisper") or "ggml-large-v3-turbo.bin"
IDIOMA = CFG.get("idioma") or "auto"
MODELO_RESUMO = CFG.get("modelo_resumo") or "qwen3.5:9b"
IDIOMA_RESUMO = CFG.get("idioma_resumo") or "português do Brasil"  # idioma em que o resumo é escrito
OLLAMA = (CFG.get("ollama_url") or "http://127.0.0.1:11434").rstrip("/")


def achar(nome):
    caminho = shutil.which(nome, path="/opt/homebrew/bin:/usr/local/bin:/usr/bin:" + os.environ.get("PATH", ""))
    return caminho or sys.exit(f"{nome} não encontrado. Instale com: brew install ffmpeg whisper-cpp")


SECOES = {
    "resumo": "Resumo",
    "decisoes": "Decisões",
    "minhas_tarefas": "Minhas tarefas",
    "tarefas_dos_outros": "Tarefas dos outros",
    "perguntas_em_aberto": "Perguntas em aberto",
}
INSTRUCAO = f"""Você resume reuniões em {IDIOMA_RESUMO}, mesmo que a conversa seja em outro idioma.
Na transcrição, "Eu" é o dono do resumo e "Outros" são as demais pessoas.
Use somente o que foi dito. Não invente nomes, prazos ou tarefas. Se uma seção não tiver nada, devolva lista vazia.
resumo: pontos principais, um por item. decisoes: o que ficou decidido.
minhas_tarefas: o que "Eu" ficou de fazer, com prazo se foi dito.
tarefas_dos_outros: o que outra pessoa ficou de fazer, com o nome se foi dito.
perguntas_em_aberto: o que ficou sem resposta.
tema: título de até 8 palavras com o assunto principal da reunião."""


def transcrever(pasta, trilha, atraso):
    wav = pasta / f"{trilha}.wav"
    if not wav.exists():
        subprocess.run([achar("ffmpeg"), "-loglevel", "error", "-n", "-i", pasta / f"{trilha}.mov",
                        "-af", "aresample=async=1", "-ar", "16000", "-ac", "1", wav], check=True)
    saida = pasta / f"transcricao-{trilha}"
    subprocess.run([achar("whisper-cli"), "-m", MODELOS / MODELO_WHISPER, "-f", wav,
                    "-l", IDIOMA, "--vad", "-vm", MODELOS / "ggml-silero-v5.1.2.bin",
                    "-oj", "-of", saida, "-np"], check=True, stdout=subprocess.DEVNULL)
    dados = json.loads(Path(f"{saida}.json").read_text(errors="replace"))
    quem = "Eu" if trilha == "mic" else "Outros"
    return [(t["offsets"]["from"] / 1000 + atraso, quem, t["text"].strip())
            for t in dados["transcription"] if t["text"].strip()]


def blocos(linhas, limite=30000):
    """Divide a transcrição para caber no contexto do modelo."""
    bloco = ""
    for linha in linhas:
        if bloco and len(bloco) + len(linha) > limite:
            yield bloco
            bloco = ""
        bloco += linha + "\n"
    if bloco:
        yield bloco


def resumir(texto):
    lista = {"type": "array", "items": {"type": "string"}}
    pedido = {
        "model": MODELO_RESUMO, "stream": False, "think": False,
        "format": {"type": "object", "properties": {**{s: lista for s in SECOES}, "tema": {"type": "string"}},
                   "required": [*SECOES, "tema"]},
        "options": {"num_ctx": 16384, "temperature": 0.2},
        "messages": [{"role": "system", "content": INSTRUCAO}, {"role": "user", "content": texto}],
    }
    req = urllib.request.Request(f"{OLLAMA}/api/chat", json.dumps(pedido).encode(),
                                 {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=900) as r:
            return json.loads(json.load(r)["message"]["content"])
    except urllib.error.HTTPError as e:
        if e.code == 404:
            sys.exit(f"Modelo {MODELO_RESUMO} não instalado no Ollama. Rode: ollama pull {MODELO_RESUMO}")
        raise
    except urllib.error.URLError:
        sys.exit(f"Ollama não está rodando em {OLLAMA}. Abra o app Ollama (open -a Ollama) e tente de novo.")


def pagina(titulo, resumo, linhas, tema=""):
    partes = []
    for chave, nome in SECOES.items():
        itens = "".join(f"<li>{html.escape(i)}</li>" for i in resumo.get(chave, []))
        partes.append(f"<h2>{nome}</h2>" + (f"<ul>{itens}</ul>" if itens else "<p>Nada.</p>"))
    fala = "".join(f"<p><code>{html.escape(l)}</code></p>" for l in linhas) or "<p>Nenhuma fala detectada.</p>"
    return f"""<!doctype html><html lang="pt-BR"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Reunião {titulo}</title>
<style>:root{{color-scheme:dark;--fundo:#0f1115;--texto:#e6e8ee;--cartao:#181b22;--borda:#2a2f3a}}
:root[data-tema=claro]{{color-scheme:light;--fundo:#fff;--texto:#1b1f27;--cartao:#f4f5f8;--borda:#d9dce3}}
body{{font:16px/1.6 system-ui;max-width:44rem;margin:2rem auto;padding:0 1rem;background:var(--fundo);color:var(--texto)}}
h2{{margin-top:2rem}}code{{font:14px/1.5 system-ui}}
#tema{{position:fixed;top:1rem;right:1rem;background:var(--cartao);color:var(--texto);border:1px solid var(--borda);border-radius:8px;padding:.45rem .9rem;cursor:pointer}}</style>
<script>document.documentElement.dataset.tema=localStorage.getItem("tema")||(matchMedia("(prefers-color-scheme: light)").matches?"claro":"escuro")</script>
<button id="tema"></button>
<script>const b=document.getElementById("tema"),r=document.documentElement;function t(x){{r.dataset.tema=x;localStorage.setItem("tema",x);b.textContent=x=="claro"?"🌙 Tema escuro":"☀️ Tema claro"}}
b.onclick=()=>t(r.dataset.tema=="claro"?"escuro":"claro");t(r.dataset.tema)</script>
<h1>{html.escape(tema) or "Reunião"}</h1><p>{titulo}</p>{"".join(partes)}<h2>Transcrição completa</h2>{fala}</html>"""


PAGINA_INDICE = r"""<!doctype html><html lang="pt-BR"><meta charset="utf-8"><title>Reuniões</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>
:root{color-scheme:dark;--fundo:#0f1115;--cartao:#181b22;--borda:#2a2f3a;--texto:#e6e8ee;--suave:#9aa3b2;--azul:#7aa2ff;--vermelho:#ff7a7a;--hover:#1e222b}
:root[data-tema=claro]{color-scheme:light;--fundo:#ffffff;--cartao:#f4f5f8;--borda:#d9dce3;--texto:#1b1f27;--suave:#5d6675;--azul:#2a5bd7;--vermelho:#c62828;--hover:#e9ebf1}
header{display:flex;justify-content:space-between;align-items:center}h1{margin:.3rem 0}
body{font:15px/1.5 system-ui;max-width:72rem;margin:2rem auto;padding:0 1rem;background:var(--fundo);color:var(--texto)}
input{width:100%;padding:.65rem .85rem;font-size:1rem;margin:.5rem 0 1rem;box-sizing:border-box;background:var(--cartao);color:var(--texto);border:1px solid var(--borda);border-radius:8px;outline:none}
input:focus{border-color:var(--azul)}input::placeholder{color:var(--suave)}
table{width:100%;border-collapse:collapse;background:var(--cartao);border-radius:8px;overflow:hidden}
th,td{text-align:left;padding:.6rem .7rem;border-bottom:1px solid var(--borda);vertical-align:top}
th{white-space:nowrap;color:var(--suave);font-weight:600}tr:hover td{background:var(--hover)}td.n{text-align:center}
a{color:var(--azul);text-decoration:none}a:hover{text-decoration:underline}a.apagar{color:var(--vermelho)}
nav{display:flex;gap:1rem;align-items:center;margin-top:1rem;color:var(--suave)}
button{background:var(--cartao);color:var(--texto);border:1px solid var(--borda);border-radius:8px;padding:.45rem .9rem;font-size:.95rem;cursor:pointer}
button:hover:not(:disabled){border-color:var(--azul)}button:disabled{opacity:.4;cursor:default}
</style>
<header><h1>Reuniões</h1><button id="tema"></button></header>
<input id="q" placeholder="Buscar por tema, resumo, decisão ou tarefa" autofocus>
<table><thead><tr><th>Data</th><th>Hora</th><th>Duração</th><th>Tema</th><th>Resumo</th><th>Decisões</th><th>Minhas tarefas</th><th>Ação</th></tr></thead>
<tbody id="t"></tbody></table>
<nav><button id="ant">Anterior</button><span id="info"></span><button id="prox">Próxima</button></nav>
<script>
const R = __DADOS__, POR = 10;
const raiz = document.documentElement, botaoTema = document.getElementById("tema");
function aplicarTema(t) { raiz.dataset.tema = t; localStorage.setItem("tema", t); botaoTema.textContent = t == "claro" ? "🌙 Tema escuro" : "☀️ Tema claro"; }
botaoTema.onclick = () => aplicarTema(raiz.dataset.tema == "claro" ? "escuro" : "claro");
aplicarTema(localStorage.getItem("tema") || (matchMedia("(prefers-color-scheme: light)").matches ? "claro" : "escuro"));
let pg = 0, vis = R;
const sem = t => t.toLowerCase().normalize("NFD").replace(/\p{M}/gu, "");
const feito = r => sem([r.tema, ...r.resumo, ...r.decisoes, ...r.minhas_tarefas, ...r.tarefas_dos_outros, ...r.perguntas_em_aberto].join(" "));
R.forEach(r => r.texto = feito(r));
function celula(tr, texto, classe) { const td = tr.insertCell(); td.textContent = texto; if (classe) td.className = classe; return td; }
function desenhar() {
  const paginas = Math.max(1, Math.ceil(vis.length / POR));
  pg = Math.min(pg, paginas - 1);
  const t = document.getElementById("t"); t.replaceChildren();
  for (const r of vis.slice(pg * POR, pg * POR + POR)) {
    const [d, h] = r.pasta.split("_"), [a, m, dia] = d.split("-"), [hh, mm] = h.split("-");
    const tr = t.insertRow();
    celula(tr, `${dia}/${m}/${a}`); celula(tr, `${hh}:${mm}`); celula(tr, r.duracao_min + " min");
    const link = document.createElement("a"); link.href = `${r.pasta}/${r.pagina}`; link.textContent = r.tema || "(sem tema)";
    tr.insertCell().append(link);
    const td = celula(tr, (r.resumo[0] || "").slice(0, 140)); td.title = r.resumo.join("\n");
    celula(tr, r.decisoes.length, "n"); celula(tr, r.minhas_tarefas.length, "n");
    const x = document.createElement("a"); x.className = "apagar"; x.textContent = "Apagar";
    x.href = "reunioes-apagar://apagar?pasta=" + encodeURIComponent(r.pasta);
    x.onclick = () => { addEventListener("focus", () => location.reload(), { once: true }); };
    tr.insertCell().append(x);
  }
  document.getElementById("info").textContent = `Página ${pg + 1} de ${paginas} · ${vis.length} reuniões`;
  document.getElementById("ant").disabled = pg == 0; document.getElementById("prox").disabled = pg >= paginas - 1;
}
document.getElementById("q").oninput = e => { const q = sem(e.target.value.trim()); vis = R.filter(r => r.texto.includes(q)); pg = 0; desenhar(); };
document.getElementById("ant").onclick = () => { pg--; desenhar(); };
document.getElementById("prox").onclick = () => { pg++; desenhar(); };
desenhar();
</script></html>"""


def indice(raiz):
    """index.html: tabela com busca e paginação, da reunião mais nova para a mais antiga."""
    dados = [json.loads(p.read_text()) for p in sorted(raiz.glob("20*/resumo*.json"), reverse=True)]
    # "</" dentro do JSON fecharia a tag script
    (raiz / "index.html").write_text(PAGINA_INDICE.replace("__DADOS__", json.dumps(dados).replace("</", "<\\/")))


def main(pasta):
    inicios = json.loads((pasta / "inicio.json").read_text())
    zero = min(inicios.values())
    falas = sorted(f for trilha, t in inicios.items() for f in transcrever(pasta, trilha, t - zero))
    linhas = [f"[{int(s) // 60:02d}:{int(s) % 60:02d}] {quem}: {texto}" for s, quem, texto in falas]

    resumo = {s: [] for s in SECOES}
    tema = ""
    for bloco in blocos(linhas):
        parte = resumir(bloco)
        tema = tema or parte.get("tema", "")
        for s in SECOES:
            resumo[s] += parte.get(s, [])

    destino, n = pasta / "resumo.html", 2
    while destino.exists():
        destino, n = pasta / f"resumo-{n}.html", n + 1
    destino.write_text(pagina(html.escape(pasta.name), resumo, linhas, tema))
    duracao = float(subprocess.run([achar("ffprobe"), "-v", "error", "-show_entries", "format=duration",
                                    "-of", "csv=p=0", pasta / "sistema.mov"], capture_output=True, text=True).stdout or 0)
    destino.with_suffix(".json").write_text(json.dumps(
        {"pasta": pasta.name, "pagina": destino.name, "tema": tema, "duracao_min": round(duracao / 60), **resumo}))
    print(destino)
    indice(pasta.parent)
    subprocess.run(["/usr/bin/open", destino])


if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
