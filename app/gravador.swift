// Ícone fixo na barra de menu: inicia e para a gravação do microfone e do áudio do computador (arquivos separados).
import AVFoundation
import Cocoa
import IOKit.pwr_mgt
import ScreenCaptureKit
import ServiceManagement

let programa = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("app") // onde está o processar.py
let configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/GravarReuniao/config.json")
let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"

func lerConfig() -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: Data(contentsOf: configURL))) as? [String: Any] ?? [:]
}

// pasta das gravações: a da janela Configurações, ou ~/Reunioes
var raiz: URL {
    let pasta = (lerConfig()["pasta"] as? String).map { ($0 as NSString).expandingTildeInPath } ?? ""
    return pasta.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Reunioes") : URL(fileURLWithPath: pasta)
}

func anotar(_ texto: String) {
    let arquivo = programa.appendingPathComponent("gravador.log")
    if !FileManager.default.fileExists(atPath: arquivo.path) { FileManager.default.createFile(atPath: arquivo.path, contents: nil) }
    guard let h = try? FileHandle(forWritingTo: arquivo) else { return }
    _ = try? h.seekToEnd()
    try? h.write(contentsOf: Data("\(Date()) \(texto)\n".utf8))
}

final class Trilha {
    let url: URL
    var writer: AVAssetWriter?
    var input: AVAssetWriterInput?
    var inicio: Double?

    init(_ url: URL) { self.url = url }

    func gravar(_ buffer: CMSampleBuffer) {
        guard buffer.isValid, let formato = buffer.formatDescription,
              let audio = formato.audioStreamBasicDescription else { return }
        if writer == nil {
            guard let w = try? AVAssetWriter(outputURL: url, fileType: .mov) else { return }
            // salva em pedaços: se o app cair, o que já foi gravado continua legível
            w.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
            let i = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: audio.mSampleRate,
                AVNumberOfChannelsKey: min(Int(audio.mChannelsPerFrame), 2),
            ], sourceFormatHint: formato)
            i.expectsMediaDataInRealTime = true
            w.add(i)
            guard w.startWriting() else { return }
            w.startSession(atSourceTime: buffer.presentationTimeStamp)
            writer = w
            input = i
            inicio = buffer.presentationTimeStamp.seconds
        }
        if input?.isReadyForMoreMediaData == true { input?.append(buffer) }
    }

    func fechar() async {
        guard let writer, writer.status == .writing else { return }
        input?.markAsFinished()
        await writer.finishWriting()
    }
}

// Janela Configurações: grava em config.json, que o processar.py também lê
final class Ajustes: NSObject {
    let janela = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 320), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let pasta = NSTextField(), idioma = NSPopUpButton(frame: .zero, pullsDown: false), resumo = NSTextField(), whisper = NSTextField(), modelos = NSTextField()
    let auto = NSButton(checkboxWithTitle: "Transcrever e resumir sozinho ao parar", target: nil, action: nil)
    let abrir = NSButton(checkboxWithTitle: "Abrir ao ligar o Mac", target: nil, action: nil)

    override init() {
        super.init()
        janela.title = "Configurações"
        janela.isReleasedWhenClosed = false
        let idiomas = [("Automático (detectar)", "auto"), ("Português", "pt"), ("Inglês", "en"), ("Espanhol", "es"), ("Francês", "fr"),
                       ("Alemão", "de"), ("Italiano", "it"), ("Japonês", "ja"), ("Chinês", "zh"), ("Russo", "ru")]
        for (nome, codigo) in idiomas {
            idioma.addItem(withTitle: nome)
            idioma.lastItem?.representedObject = codigo
        }
        let escolher = NSButton(title: "Escolher…", target: self, action: #selector(escolherPasta))
        let linhas: [[NSView]] = [
            [NSTextField(labelWithString: "Pasta das gravações"), pasta, escolher],
            [NSTextField(labelWithString: "Idioma da transcrição"), idioma],
            [NSTextField(labelWithString: "Modelo do resumo (Ollama)"), resumo],
            [NSTextField(labelWithString: "Modelo do Whisper (arquivo)"), whisper],
            [NSTextField(labelWithString: "Pasta dos modelos"), modelos],
            [NSView(), auto],
            [NSView(), abrir],
        ]
        let grade = NSGridView(views: linhas)
        grade.rowSpacing = 14
        grade.columnSpacing = 12
        grade.column(at: 0).xPlacement = .trailing
        grade.column(at: 1).width = 320
        grade.rowAlignment = .firstBaseline
        for c in [pasta, resumo, whisper, modelos] { c.usesSingleLineMode = true }
        let salvar = NSButton(title: "Salvar", target: self, action: #selector(salvar))
        salvar.keyEquivalent = "\r"
        let cancelar = NSButton(title: "Cancelar", target: self, action: #selector(cancelar))
        let botoes = NSStackView(views: [cancelar, salvar])
        let pilha = NSStackView(views: [grade, botoes])
        pilha.orientation = .vertical
        pilha.alignment = .trailing
        pilha.spacing = 18
        pilha.translatesAutoresizingMaskIntoConstraints = false
        let fundo = NSView()
        fundo.addSubview(pilha)
        NSLayoutConstraint.activate([
            pilha.topAnchor.constraint(equalTo: fundo.topAnchor, constant: 28),
            pilha.bottomAnchor.constraint(equalTo: fundo.bottomAnchor, constant: -24),
            pilha.leadingAnchor.constraint(equalTo: fundo.leadingAnchor, constant: 32),
            pilha.trailingAnchor.constraint(equalTo: fundo.trailingAnchor, constant: -32),
        ])
        janela.contentView = fundo
        janela.setContentSize(fundo.fittingSize)
    }

    func mostrar() {
        let c = lerConfig()
        pasta.stringValue = c["pasta"] as? String ?? raiz.path
        let codigo = c["idioma"] as? String ?? "auto"
        if !idioma.itemArray.contains(where: { $0.representedObject as? String == codigo }) {
            idioma.addItem(withTitle: codigo) // código salvo à mão que não está na lista
            idioma.lastItem?.representedObject = codigo
        }
        idioma.selectItem(at: idioma.itemArray.firstIndex { $0.representedObject as? String == codigo } ?? 0)
        resumo.stringValue = c["modelo_resumo"] as? String ?? "qwen3.5:9b"
        whisper.stringValue = c["modelo_whisper"] as? String ?? "ggml-large-v3-turbo.bin"
        modelos.stringValue = c["pasta_modelos"] as? String ?? "~/.cache/whisper.cpp"
        auto.state = (c["resumo_automatico"] as? Bool ?? FileManager.default.fileExists(atPath: programa.appendingPathComponent("automatico").path)) ? .on : .off
        abrir.state = SMAppService.mainApp.status == .enabled ? .on : .off
        janela.center()
        NSApp.activate(ignoringOtherApps: true)
        janela.makeKeyAndOrderFront(nil)
    }

    @objc func escolherPasta() {
        let painel = NSOpenPanel()
        painel.canChooseFiles = false
        painel.canChooseDirectories = true
        painel.canCreateDirectories = true
        if painel.runModal() == .OK, let u = painel.url {
            pasta.stringValue = u.path
            let casa = NSHomeDirectory()
            let sensivel = ["\(casa)/Documents", "\(casa)/Desktop", "\(casa)/Library/Mobile Documents", "/Volumes/"].contains { u.path.hasPrefix($0) }
            if sensivel {
                let aviso = NSAlert()
                aviso.messageText = "Essa pasta pede permissão extra"
                aviso.informativeText = "O macOS pode pedir autorização de acesso a arquivos para gravar aqui. A pasta padrão ~/Reunioes evita esses avisos."
                aviso.runModal()
            }
        }
    }

    @objc func cancelar() { janela.orderOut(nil) }

    @objc func salvar() {
        let c: [String: Any] = [
            "pasta": pasta.stringValue, "idioma": idioma.selectedItem?.representedObject as? String ?? "auto", "modelo_resumo": resumo.stringValue,
            "modelo_whisper": whisper.stringValue, "pasta_modelos": modelos.stringValue,
            "resumo_automatico": auto.state == .on,
        ]
        do {
            try FileManager.default.createDirectory(at: configURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: c, options: [.prettyPrinted, .sortedKeys]).write(to: configURL)
            try FileManager.default.createDirectory(at: raiz, withIntermediateDirectories: true)
            if abrir.state == .on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            janela.orderOut(nil)
        } catch {
            let aviso = NSAlert()
            aviso.messageText = "Não consegui salvar"
            aviso.informativeText = error.localizedDescription
            aviso.runModal()
        }
    }
}

// O que precisa estar instalado para transcrever e resumir; nome, ok e o comando que resolve
struct Dep { let nome: String; let ok: Bool; let comando: String }

func conferirDeps() -> [Dep] {
    let c = lerConfig()
    let modelos = ((c["pasta_modelos"] as? String ?? "~/.cache/whisper.cpp") as NSString).expandingTildeInPath
    let whisper = c["modelo_whisper"] as? String ?? "ggml-large-v3-turbo.bin"
    let resumo = c["modelo_resumo"] as? String ?? "qwen3.5:9b"
    let pastas = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
    func achou(_ n: String) -> Bool { pastas.contains { FileManager.default.isExecutableFile(atPath: "\($0)/\(n)") } }
    func existe(_ p: String) -> Bool { FileManager.default.fileExists(atPath: p) }

    // o python3 do sistema sem as ferramentas do Xcode abre um pop-up de instalação: nunca roda para testar
    let xcode = Process()
    xcode.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    xcode.arguments = ["-p"]
    xcode.standardOutput = FileHandle.nullDevice
    xcode.standardError = FileHandle.nullDevice
    let temXcode = (try? xcode.run()) != nil && { xcode.waitUntilExit(); return xcode.terminationStatus == 0 }()
    let python = existe("/opt/homebrew/bin/python3") || existe("/usr/local/bin/python3") || (existe("/usr/bin/python3") && temXcode)

    // Ollama: responde em /api/tags com a lista de modelos
    var ollamaOk = false
    var modelos_ollama: [String] = []
    var req = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/tags")!)
    req.timeoutInterval = 1.5
    let sem = DispatchSemaphore(value: 0)
    URLSession.shared.dataTask(with: req) { dados, resposta, _ in
        if (resposta as? HTTPURLResponse)?.statusCode == 200, let dados,
           let j = try? JSONSerialization.jsonObject(with: dados) as? [String: Any] {
            ollamaOk = true
            modelos_ollama = (j["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        }
        sem.signal()
    }.resume()
    sem.wait()
    let temModelo = modelos_ollama.contains { $0 == resumo || $0 == resumo + ":latest" }
    let abrirOllama = existe("/Applications/Ollama.app") || achou("ollama") ? "open -a Ollama" : "brew install ollama"

    return [
        Dep(nome: "Python 3", ok: python, comando: "brew install python"),
        Dep(nome: "ffmpeg", ok: achou("ffmpeg"), comando: "brew install ffmpeg"),
        Dep(nome: "whisper-cli", ok: achou("whisper-cli"), comando: "brew install whisper-cpp"),
        Dep(nome: "Modelo do Whisper", ok: existe("\(modelos)/\(whisper)"),
            comando: "mkdir -p \(modelos) && curl -L -o \(modelos)/\(whisper) https://huggingface.co/ggerganov/whisper.cpp/resolve/main/\(whisper)"),
        Dep(nome: "Modelo de silêncio (VAD)", ok: existe("\(modelos)/ggml-silero-v5.1.2.bin"),
            comando: "mkdir -p \(modelos) && curl -L -o \(modelos)/ggml-silero-v5.1.2.bin https://huggingface.co/ggml-org/whisper-vad/resolve/main/ggml-silero-v5.1.2.bin"),
        Dep(nome: "Ollama rodando", ok: ollamaOk, comando: abrirOllama),
        Dep(nome: "Modelo do resumo (\(resumo))", ok: temModelo, comando: "ollama pull \(resumo)"),
    ]
}

// Janela Permissões: mostra o que o macOS precisa liberar, com ✓/✗ ao vivo e atalho para cada ajuste
final class Permissoes: NSObject {
    let janela = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 300), styleMask: [.titled, .closable], backing: .buffered, defer: false)
    let icones = [NSImageView(), NSImageView(), NSImageView()]
    let botoes = [NSButton(), NSButton(), NSButton()]
    let continuar = NSButton(title: "Continuar", target: nil, action: nil)
    let nota = NSTextField(wrappingLabelWithString: "")
    var timer: Timer?
    var deps: [Dep] = []
    var conferindo = false
    var ultimaConferencia = Date.distantPast
    let iconesDep = (0..<7).map { _ in NSImageView() }
    let botoesDep = (0..<7).map { _ in NSButton() }
    let nomesDep = (0..<7).map { _ in NSTextField(labelWithString: "") }

    var microfoneOk: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    var telaOk: Bool { CGPreflightScreenCaptureAccess() }
    var obrigatoriasOk: Bool { microfoneOk && telaOk }

    // permissão de tela vista por um processo novo (o atual só enxerga o que valia ao abrir)
    var telaLiberada: Bool {
        let p = Process()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["--checar-tela"]
        guard (try? p.run()) != nil else { return telaOk }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    override init() {
        super.init()
        janela.title = "Permissões"
        janela.isReleasedWhenClosed = false
        let titulos = ["Microfone", "Gravação de tela e áudio do sistema", "Abrir ao ligar o Mac (opcional)"]
        let acoes = [#selector(pedirMicrofone), #selector(pedirTela), #selector(pedirAbrir)]
        var linhas: [NSView] = []
        let intro = NSTextField(wrappingLabelWithString: "O Gravar Reunião precisa de duas permissões do macOS para ouvir o seu microfone e o áudio da reunião. Nada sai do seu Mac.")
        intro.preferredMaxLayoutWidth = 456
        linhas.append(intro)
        for i in 0..<3 {
            icones[i].widthAnchor.constraint(equalToConstant: 22).isActive = true
            icones[i].heightAnchor.constraint(equalToConstant: 22).isActive = true
            botoes[i].bezelStyle = .rounded
            botoes[i].target = self
            botoes[i].action = acoes[i]
            botoes[i].widthAnchor.constraint(equalToConstant: 110).isActive = true
            let nome = NSTextField(labelWithString: titulos[i])
            nome.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let linha = NSStackView(views: [icones[i], nome, botoes[i]])
            linha.spacing = 10
            linha.widthAnchor.constraint(equalToConstant: 456).isActive = true
            linhas.append(linha)
        }
        nota.textColor = .secondaryLabelColor
        nota.preferredMaxLayoutWidth = 456
        linhas.append(nota)
        let titulo = NSTextField(labelWithString: "Programas necessários para transcrever e resumir")
        titulo.font = .boldSystemFont(ofSize: 13)
        linhas.append(titulo)
        for i in 0..<7 {
            iconesDep[i].widthAnchor.constraint(equalToConstant: 22).isActive = true
            iconesDep[i].heightAnchor.constraint(equalToConstant: 22).isActive = true
            botoesDep[i].bezelStyle = .rounded
            botoesDep[i].tag = i
            botoesDep[i].target = self
            botoesDep[i].action = #selector(copiarComando(_:))
            botoesDep[i].widthAnchor.constraint(equalToConstant: 140).isActive = true
            nomesDep[i].setContentHuggingPriority(.defaultLow, for: .horizontal)
            nomesDep[i].stringValue = "…"
            let linha = NSStackView(views: [iconesDep[i], nomesDep[i], botoesDep[i]])
            linha.spacing = 10
            linha.widthAnchor.constraint(equalToConstant: 456).isActive = true
            linhas.append(linha)
        }
        let reiniciar = NSButton(title: "Reiniciar app", target: self, action: #selector(reiniciar))
        let depois = NSButton(title: "Agora não", target: self, action: #selector(fechar))
        continuar.target = self
        continuar.action = #selector(fechar)
        continuar.keyEquivalent = "\r"
        linhas.append(NSStackView(views: [reiniciar, depois, continuar]))
        let pilha = NSStackView(views: linhas)
        pilha.orientation = .vertical
        pilha.alignment = .leading
        pilha.spacing = 16
        pilha.translatesAutoresizingMaskIntoConstraints = false
        let fundo = NSView()
        fundo.addSubview(pilha)
        NSLayoutConstraint.activate([
            pilha.topAnchor.constraint(equalTo: fundo.topAnchor, constant: 28),
            pilha.bottomAnchor.constraint(equalTo: fundo.bottomAnchor, constant: -24),
            pilha.leadingAnchor.constraint(equalTo: fundo.leadingAnchor, constant: 32),
            pilha.trailingAnchor.constraint(equalTo: fundo.trailingAnchor, constant: -32),
        ])
        janela.contentView = fundo
        janela.setContentSize(fundo.fittingSize)
    }

    func mostrar() {
        atualizar()
        janela.center()
        NSApp.activate(ignoringOtherApps: true)
        janela.makeKeyAndOrderFront(nil)
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self, self.janela.isVisible else { return t.invalidate() }
            self.atualizar()
        }
    }

    func marcar(_ i: Int, _ ok: Bool, pedir: String) {
        icones[i].image = NSImage(systemSymbolName: ok ? "checkmark.circle.fill" : "xmark.circle.fill", accessibilityDescription: nil)
        icones[i].contentTintColor = ok ? .systemGreen : .systemRed
        botoes[i].title = ok ? "Liberado" : pedir
        botoes[i].isEnabled = !ok
    }

    func atualizar() {
        marcar(0, microfoneOk, pedir: "Permitir")
        let liberada = telaLiberada
        marcar(1, liberada, pedir: "Abrir Ajustes")
        if liberada && !telaOk { botoes[1].title = "Reiniciar app"; botoes[1].isEnabled = true } // liberada, mas só vale após reabrir
        marcar(2, SMAppService.mainApp.status == .enabled, pedir: "Ligar")
        continuar.isEnabled = microfoneOk && telaOk
        atualizarDeps()
        nota.stringValue = liberada ? (telaOk ? "" : "Liberado. Clique em Reiniciar app para a permissão valer.") : "Em Gravação de Tela e Áudio do Sistema, ligue \"Gravar Reunião\" na lista de cima. Depois clique em Reiniciar app: o macOS só vale a permissão num app aberto de novo."
    }

    // a conferência (rede do Ollama) roda em fila de fundo, no máximo a cada 3 s; a tela só lê o resultado
    func atualizarDeps() {
        if !conferindo && Date().timeIntervalSince(ultimaConferencia) > 3 {
            conferindo = true
            DispatchQueue.global().async {
                let r = conferirDeps()
                DispatchQueue.main.async { self.deps = r; self.conferindo = false; self.ultimaConferencia = Date() }
            }
        }
        for (i, d) in deps.enumerated() where i < 7 {
            nomesDep[i].stringValue = d.nome
            iconesDep[i].image = NSImage(systemSymbolName: d.ok ? "checkmark.circle.fill" : "xmark.circle.fill", accessibilityDescription: nil)
            iconesDep[i].contentTintColor = d.ok ? .systemGreen : .systemRed
            botoesDep[i].title = d.ok ? "Ok" : "Copiar comando"
            botoesDep[i].isEnabled = !d.ok
        }
    }

    @objc func copiarComando(_ b: NSButton) {
        guard b.tag < deps.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(deps[b.tag].comando, forType: .string)
        b.title = "Copiado ✓"
    }

    func abrirAjuste(_ painel: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(painel)")!)
    }

    @objc func pedirMicrofone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        } else {
            abrirAjuste("Privacy_Microphone")
        }
    }

    @objc func pedirTela() {
        if telaLiberada { return reiniciar() }
        if !telaOk { _ = CGRequestScreenCaptureAccess() }
        abrirAjuste("Privacy_ScreenCapture")
    }

    @objc func pedirAbrir() {
        try? SMAppService.mainApp.register()
        if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }

    @objc func reiniciar() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", Bundle.main.bundleURL.path]
        try? p.run()
        NSApp.terminate(nil)
    }

    @objc func fechar() { janela.orderOut(nil) }
}

final class Gravador: NSObject, NSApplicationDelegate, NSMenuDelegate, SCStreamOutput, SCStreamDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let icone = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Gravar reunião")
    let fila = DispatchQueue(label: "audio")
    let iniciar = NSMenuItem(title: "Iniciar gravação", action: #selector(começarGravação), keyEquivalent: "")
    let parar = NSMenuItem(title: "Parar e salvar", action: #selector(pararGravação), keyEquivalent: "")
    let microfones = NSMenuItem(title: "Microfone padrão", action: nil, keyEquivalent: "")
    let reserva = NSMenuItem(title: "Microfone reserva (se o favorito faltar)", action: nil, keyEquivalent: "")
    let uso = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let favoritos = NSMenu()
    let reservas = NSMenu()
    let consultar = NSMenuItem(title: "Consultar gravações e anotações", action: #selector(abrirLista), keyEquivalent: "")
    var stream: SCStream?
    var pasta: URL!
    var mic: Trilha!
    var sistema: Trilha!
    var ocupado = false // gravando ou resumindo
    var ajustes: Ajustes?
    var acordado: IOPMAssertionID = 0 // impede o Mac de dormir por inatividade enquanto grava
    let permissoes = Permissoes()

    func applicationDidFinishLaunching(_: Notification) {
        anotar("abriu")
        if lerConfig()["abrir_ao_ligar"] == nil && !FileManager.default.fileExists(atPath: configURL.path) { try? SMAppService.mainApp.register() } // 1ª vez: abre junto com o Mac; depois vale o que está nas Configurações
        let menu = NSMenu()
        for i in [iniciar, parar] { i.target = self; menu.addItem(i) }
        menu.addItem(.separator())
        favoritos.delegate = self
        reservas.delegate = self
        microfones.submenu = favoritos
        reserva.submenu = reservas
        menu.delegate = self
        consultar.target = self
        menu.addItem(microfones)
        menu.addItem(reserva)
        uso.isEnabled = false
        menu.addItem(uso)
        menu.addItem(consultar)
        menu.addItem(.separator())
        let liberar = NSMenuItem(title: "Permissões…", action: #selector(abrirPermissoes), keyEquivalent: "")
        liberar.target = self
        menu.addItem(liberar)
        let ajuste = NSMenuItem(title: "Configurações…", action: #selector(abrirAjustes), keyEquivalent: ",")
        ajuste.target = self
        menu.addItem(ajuste)
        menu.addItem(NSMenuItem(title: "Sair", action: #selector(NSApplication.terminate(_:)), keyEquivalent: ""))
        item.menu = menu
        ocioso()
        if !permissoes.obrigatoriasOk { permissoes.mostrar() } // 1º uso: mostra o que falta liberar
        else {
            DispatchQueue.global().async {
                let faltaAlgo = conferirDeps().contains { !$0.ok }
                DispatchQueue.main.async { if faltaAlgo { self.permissoes.mostrar() } }
            }
        }
    }

    func listaMicrofones() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified).devices
    }

    // padrão salvo, se conectado; senão a reserva; senão o microfone selecionado no sistema
    func microfoneEscolhido() -> AVCaptureDevice? {
        let todos = listaMicrofones()
        for chave in ["micFavorito", "micReserva"] {
            if let id = UserDefaults.standard.string(forKey: chave), let d = todos.first(where: { $0.uniqueID == id }) { return d }
        }
        return AVCaptureDevice.default(for: .audio)
    }

    // um submenu por papel; o mic salvo e desconectado continua na lista, marcado
    func montarSubmenu(_ menu: NSMenu, chave: String) {
        menu.removeAllItems()
        let salvo = UserDefaults.standard.string(forKey: chave)
        let conectados = listaMicrofones()
        let sistema = AVCaptureDevice.default(for: .audio)?.localizedName ?? "padrão do Mac"
        var opcoes: [(String, String)] = [(chave == "micFavorito" ? "Do sistema (agora: \(sistema))" : "Nenhum", "")]
        opcoes += conectados.map { ($0.localizedName, $0.uniqueID) }
        if let s = salvo, !conectados.contains(where: { $0.uniqueID == s }) {
            opcoes.append(("\(UserDefaults.standard.string(forKey: chave + "Nome") ?? s) (desconectado)", s))
        }
        for (nome, id) in opcoes {
            let i = NSMenuItem(title: nome, action: #selector(escolherMicrofone(_:)), keyEquivalent: "")
            i.target = self
            i.representedObject = [chave, id, nome]
            i.state = id == (salvo ?? "") ? .on : .off
            menu.addItem(i)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === item.menu { atualizarUso() }
        if menu === favoritos { montarSubmenu(menu, chave: "micFavorito") }
        if menu === reservas { montarSubmenu(menu, chave: "micReserva") }
    }

    @objc func escolherMicrofone(_ item: NSMenuItem) {
        guard let v = item.representedObject as? [String] else { return }
        UserDefaults.standard.set(v[1].isEmpty ? nil : v[1], forKey: v[0])
        UserDefaults.standard.set(v[1].isEmpty ? nil : v[2], forKey: v[0] + "Nome")
        atualizarUso()
    }

    func atualizarUso() { uso.title = "Vai gravar com: \(microfoneEscolhido()?.localizedName ?? "padrão do sistema")" }

    @objc func abrirPermissoes() { permissoes.mostrar() }

    @objc func abrirAjustes() {
        if ajustes == nil { ajustes = Ajustes() }
        ajustes?.mostrar()
    }

    @objc func abrirLista() {
        let lista = raiz.appendingPathComponent("index.html")
        NSWorkspace.shared.open(FileManager.default.fileExists(atPath: lista.path) ? lista : raiz)
    }

    func ocioso() {
        if acordado != 0 { IOPMAssertionRelease(acordado); acordado = 0 }
        ocupado = false
        stream = nil
        item.button?.image = icone
        item.button?.title = ""
        iniciar.isEnabled = true
        parar.isEnabled = false
    }

    func mostrar(_ texto: String) {
        item.button?.image = nil
        item.button?.title = texto
    }

    @objc func começarGravação() {
        guard !ocupado else { return }
        ocupado = true
        iniciar.isEnabled = false
        mostrar("… preparando")
        Task { @MainActor in
            do { try await começar() } catch { falhar("\(error.localizedDescription) [\(error as NSError)]") }
        }
    }

    @MainActor func começar() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            return falhar("Sem permissão de microfone.")
        }
        let conteudo = try await SCShareableContent.current
        guard let tela = conteudo.displays.first else { return falhar("Nenhuma tela encontrada.") }

        let data = DateFormatter()
        data.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        pasta = raiz.appendingPathComponent(data.string(from: Date()))
        try FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        mic = Trilha(pasta.appendingPathComponent("mic.mov"))
        sistema = Trilha(pasta.appendingPathComponent("sistema.mov"))

        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.captureMicrophone = true
        let dispositivo = microfoneEscolhido()
        config.microphoneCaptureDeviceID = dispositivo?.uniqueID
        anotar("microfone: \(dispositivo?.localizedName ?? "padrão do sistema")")
        config.width = 2 // só o áudio é salvo; o vídeo fica no mínimo
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)

        let s = SCStream(filter: SCContentFilter(display: tela, excludingWindows: []), configuration: config, delegate: self)
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: fila)
        try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: fila)
        try await s.startCapture()
        stream = s
        if acordado == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Gravando reunião" as CFString, &acordado)
        }
        mostrar("🔴 Gravando")
        parar.isEnabled = true
        anotar("gravando em \(pasta.path)")
    }

    func stream(_: SCStream, didOutputSampleBuffer buffer: CMSampleBuffer, of tipo: SCStreamOutputType) {
        if tipo == .audio { sistema.gravar(buffer) }
        if tipo == .microphone { mic.gravar(buffer) }
    }

    func stream(_: SCStream, didStopWithError erro: Error) {
        anotar("captura parou: \(erro)")
        DispatchQueue.main.async { self.pararGravação() }
    }

    @objc func pararGravação() {
        guard let stream, parar.isEnabled else { return }
        parar.isEnabled = false
        anotar("parar")
        Task { @MainActor in
            mostrar("… salvando")
            try? await stream.stopCapture()
            fila.sync {}
            await mic.fechar()
            await sistema.fechar()
            let inicios = ["mic": mic.inicio, "sistema": sistema.inicio].compactMapValues { $0 }
            try? JSONSerialization.data(withJSONObject: inicios).write(to: pasta.appendingPathComponent("inicio.json"))
            if inicios.count < 2 { return falhar("Uma das trilhas ficou vazia. Veja a pasta \(pasta.path)") }
            // sem a opção salva nas Configurações, vale o arquivo app/automatico de antes
            let auto = lerConfig()["resumo_automatico"] as? Bool ?? FileManager.default.fileExists(atPath: programa.appendingPathComponent("automatico").path)
            if auto {
                processar()
            } else {
                ocioso()
            }
        }
    }

    @MainActor func processar() {
        mostrar("… resumindo")
        let log = pasta.appendingPathComponent("processar.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = [programa.appendingPathComponent("processar.py").path, pasta.path]
        p.standardOutput = try? FileHandle(forWritingTo: log)
        p.standardError = p.standardOutput
        p.terminationHandler = { p in
            DispatchQueue.main.async {
                if p.terminationStatus == 0 { self.ocioso() } else {
                    let ultima = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").last.map { String($0.prefix(300)) }
                    self.falhar("O resumo falhou" + (ultima.map { ": \($0)" } ?? "") + ". O áudio está salvo. Veja \(log.path)")
                }
            }
        }
        do { try p.run() } catch { falhar(error.localizedDescription) }
    }

    func falhar(_ texto: String) {
        anotar("falha: \(texto)")
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            let aviso = NSAlert()
            aviso.messageText = "Gravador de reuniões"
            aviso.informativeText = texto + "\n\nPermissões: Ajustes do Sistema > Privacidade e Segurança > Microfone e Gravação de Tela e Áudio do Sistema."
            aviso.runModal()
            self.ocioso()
        }
    }
}

// Processo filho só para perguntar ao macOS: o app aberto guarda a resposta antiga, um processo novo vê a permissão atual
if CommandLine.arguments.contains("--checar-tela") { exit(CGPreflightScreenCaptureAccess() ? 0 : 1) }

let app = NSApplication.shared
let gravador = Gravador()
app.delegate = gravador
app.setActivationPolicy(.accessory)
app.run()
