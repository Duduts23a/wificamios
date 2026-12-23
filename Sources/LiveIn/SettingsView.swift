import SwiftUI
import UIKit

struct SettingsView: View {
    @ObservedObject var ctl: StreamController
    @Environment(\.dismiss) private var dismiss

    private let bitrates = [2000, 4000, 6000, 8000, 12000, 20000]
    private let fpsOptions = [24, 30, 60]

    var body: some View {
        NavigationStack {
            Form {
                Section("Perangkat") {
                    TextField("Nama (mis. Cam 1)", text: $ctl.settings.deviceName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                }

                Group {
                    Section("Video") {
                        Picker("Kamera", selection: $ctl.settings.useFrontCamera) {
                            Text("Belakang").tag(false)
                            Text("Depan").tag(true)
                        }
                        Picker("Resolusi", selection: $ctl.settings.resolution) {
                            ForEach(Resolution.allCases) { r in
                                Text(r.label).tag(r)
                            }
                        }
                        Picker("FPS", selection: $ctl.settings.fps) {
                            ForEach(fpsOptions, id: \.self) { f in
                                Text("\(f) fps").tag(f)
                            }
                        }
                        Picker("Bitrate", selection: $ctl.settings.bitrateKbps) {
                            ForEach(bitrates, id: \.self) { b in
                                Text("\(b / 1000) Mbps").tag(b)
                            }
                        }
                        Picker("Codec", selection: $ctl.settings.codec) {
                            ForEach(Codec.allCases) { c in
                                Text(c.label).tag(c)
                            }
                        }
                        Picker("Orientasi", selection: $ctl.settings.portrait) {
                            Text("Landscape").tag(false)
                            Text("Portrait").tag(true)
                        }
                    }

                    Section("Jaringan") {
                        HStack {
                            Text("Port RTSP")
                            Spacer()
                            TextField("8554", value: $ctl.settings.port, format: .number.grouping(.never))
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                        }
                    }
                }
                .disabled(ctl.isStreaming)

                if ctl.isStreaming {
                    Section {
                        Text("Pengaturan video dikunci saat streaming. Hentikan stream untuk mengubahnya.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Tips") {
                    Text("Colok charger, jaga iPhone tetap terbuka (jangan keluar dari app), dan pakai WiFi 5 GHz dengan sinyal kuat. Kalau iPhone panas, turunkan resolusi atau fps.")
                        .font(.footnote)
                }

                Section("Log") {
                    if ctl.logLines.isEmpty {
                        Text("Belum ada log").foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(ctl.logLines.suffix(30).enumerated()), id: \.offset) { _, line in
                            Text(line).font(.caption2.monospaced())
                        }
                        Button("Salin semua log") {
                            UIPasteboard.general.string = ctl.logText()
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.liBackground)
            .navigationTitle("Pengaturan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { dismiss() }
                }
            }
        }
        .tint(.liAccent)
    }
}
