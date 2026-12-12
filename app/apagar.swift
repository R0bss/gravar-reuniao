// Recebe reunioes-apagar://apagar?pasta=AAAA-MM-DD_HH-MM-SS, pergunta e move a pasta para a Lixeira (dá para recuperar).
import Cocoa

let programa = Bundle.main.bundleURL.deletingLastPathComponent() // pasta app/, onde está o processar.py
let configURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/GravarReuniao/config.json")
var raiz: URL {
    let c = (try? JSONSerialization.jsonObject(with: Data(contentsOf: configURL))) as? [String: Any]
    let pasta = (c?["pasta"] as? String).map { ($0 as NSString).expandingTildeInPath } ?? ""
    return pasta.isEmpty ? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Reunioes") : URL(fileURLWithPath: pasta)
}
let python = ["/opt/homebrew/bin/python3", "/usr/local/bin/python3", "/usr/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/python3"

final class Apagador: NSObject, NSApplicationDelegate {
    var recebeu = false

    func applicationDidFinishLaunching(_: Notification) {
        // aberto sem link: não faz nada
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if !self.recebeu { NSApp.terminate(nil) } }
    }

    func application(_: NSApplication, open urls: [URL]) {
        recebeu = true
        // o link pode vir de qualquer página: só aceita nome no formato de pasta de reunião
        guard let url = urls.first,
              let pasta = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "pasta" })?.value,
              pasta.range(of: #"^20[0-9]{2}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil
        else { return NSApp.terminate(nil) }
        let alvo = raiz.appendingPathComponent(pasta)
        guard FileManager.default.fileExists(atPath: alvo.path) else { return NSApp.terminate(nil) }

        NSApp.activate(ignoringOtherApps: true)
        let aviso = NSAlert()
        aviso.messageText = "Apagar esta reunião?"
        aviso.informativeText = "\(pasta)\n\nA pasta com áudios, transcrição e resumo vai para a Lixeira. Dá para recuperar de lá enquanto você não esvaziar."
        aviso.addButton(withTitle: "Mover para a Lixeira")
        aviso.addButton(withTitle: "Cancelar")
        guard aviso.runModal() == .alertFirstButtonReturn else { return NSApp.terminate(nil) }

        NSWorkspace.shared.recycle([alvo]) { _, erro in
            DispatchQueue.main.async {
                if let erro {
                    let falha = NSAlert()
                    falha.messageText = "Não consegui mover para a Lixeira"
                    falha.informativeText = erro.localizedDescription
                    falha.runModal()
                } else {
                    // refaz a lista sem a reunião
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: python)
                    p.arguments = ["-c", "import sys; sys.path.insert(0, sys.argv[1]); import processar as P; P.indice(P.Path(sys.argv[2]))",
                                   programa.path, raiz.path]
                    try? p.run()
                    p.waitUntilExit()
                }
                NSApp.terminate(nil)
            }
        }
    }
}

let app = NSApplication.shared
let apagador = Apagador()
app.delegate = apagador
app.setActivationPolicy(.accessory)
app.run()
