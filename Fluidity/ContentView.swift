import Combine
import Foundation
import SwiftUI
import UIKit

@MainActor
final class DumpModel: ObservableObject {
    @Published var logText = ""
    @Published var status = "Готово к запуску."
    @Published var isRunning = false
    @Published var copied = false

    private var fileHandle: FileHandle?

    private var logURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SpringBoardDump.log")
    }

    func start() {
        guard !isRunning else { return }
        guard SpringBoardDumperIsSupportedDevice() else {
            status = "Устройство или сборка не поддерживается."
            return
        }
        isRunning = true
        copied = false
        logText = ""
        status = "Инициализация KRW и подключение к SpringBoard…"
        openLogFile()
        append("[APP] SpringBoard Dumper start")

        SpringBoardDumperRun({ [weak self] line in
            DispatchQueue.main.async {
                self?.append(line)
            }
        }, { [weak self] phase in
            DispatchQueue.main.async {
                self?.handlePhase(phase)
            }
        })
    }

    func copyLog() {
        UIPasteboard.general.string = logText
        copied = true
    }

    private func openLogFile() {
        try? fileHandle?.close()
        fileHandle = nil
        let url = logURL
        FileManager.default.createFile(atPath: url.path, contents: Data())
        fileHandle = try? FileHandle(forWritingTo: url)
    }

    private func append(_ line: String) {
        if logText.isEmpty {
            logText = line
        } else {
            logText += "\n" + line
        }
        if let data = (line + "\n").data(using: .utf8) {
            try? fileHandle?.write(contentsOf: data)
        }
    }

    private func handlePhase(_ phase: Int) {
        switch phase {
        case 1:
            status = "KASLR…"
        case 2:
            status = "Kernel exploit…"
        case 3:
            status = "Поиск SpringBoard…"
        case 4:
            status = "RemoteCall: дамп rootSettings…"
        case 7:
            status = "RemoteCall: дочерние ветки…"
        case 8:
            status = "RemoteCall: завершение…"
        case 5:
            status = "Готово: дамп сохранён в Documents/SpringBoardDump.log"
            isRunning = false
            try? fileHandle?.close()
            fileHandle = nil
        case 6:
            status = "Ошибка — подробности в логе."
            isRunning = false
            try? fileHandle?.close()
            fileHandle = nil
        default:
            break
        }
    }
}

struct ContentView: View {
    @StateObject private var model = DumpModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.cyan)
                VStack(alignment: .leading, spacing: 2) {
                    Text("SpringBoard Dumper")
                        .font(.title2.weight(.bold))
                    Text("PTSettings dump через RemoteCall")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.top, 4)

            Button {
                model.start()
            } label: {
                HStack(spacing: 8) {
                    if model.isRunning {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    }
                    Text("Запустить дамп SpringBoard")
                        .fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.isRunning)

            HStack(spacing: 10) {
                Button {
                    model.copyLog()
                } label: {
                    Label("Скопировать весь лог", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(model.logText.isEmpty)

                if model.copied {
                    Text("Скопировано")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Spacer()
            }

            Text(model.status)
                .font(.footnote)
                .foregroundStyle(model.isRunning ? .secondary : .primary)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(model.logText.isEmpty ? "Лог появится здесь." : model.logText)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                        Color.clear.frame(height: 1).id("bottom")
                    }
                }
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onChange(of: model.logText) { _, _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
        .padding(16)
        .navigationTitle("SpringBoard Dumper")
        .navigationBarTitleDisplayMode(.inline)
    }
}
