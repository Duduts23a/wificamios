import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var ctl = StreamController()
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Color.liBackground.ignoresSafeArea()

            CameraPreview(session: ctl.session, portrait: ctl.settings.portrait)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                header
                Spacer()
                controls
            }
            .padding()
        }
        .sheet(isPresented: $showSettings, onDismiss: { ctl.applySettingsToPreview() }) {
            SettingsView(ctl: ctl)
        }
        .alert("Terjadi masalah", isPresented: Binding(
            get: { ctl.errorMessage != nil },
            set: { if !$0 { ctl.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(ctl.errorMessage ?? "")
        }
        .task { await ctl.preparePreview() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { ctl.scenePhaseActive() }
        }
        .statusBarHidden(true)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text("Live")
                Text("In").foregroundStyle(Color.liAccent)
            }
            .font(.title3.bold())
            HStack(spacing: 8) {
                Circle()
                    .fill(ctl.isStreaming ? Color.liStop : Color.liLive)
                    .frame(width: 10, height: 10)
                Text(ctl.settings.deviceName)
                    .font(.headline)
                Spacer()
                if ctl.hot {
                    Label("Panas", systemImage: "thermometer.high")
                        .font(.caption)
                        .foregroundStyle(Color.liWarning)
                }
            }
            Text(ctl.statusText)
                .font(.footnote)
            if ctl.isStreaming, !ctl.statsText.isEmpty {
                Text(ctl.statsText)
                    .font(.footnote.monospacedDigit())
            }
            if ctl.urls.isEmpty {
                Text("Tidak ada WiFi. Sambungkan ke WiFi atau aktifkan hotspot.")
                    .font(.footnote)
                    .foregroundStyle(Color.liWarning)
            } else {
                ForEach(ctl.urls, id: \.self) { url in
                    Button {
                        UIPasteboard.general.string = url
                    } label: {
                        Label(url, systemImage: "doc.on.doc")
                            .font(.footnote.monospaced())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liCard(.liPanel, radius: 14)
        .foregroundStyle(.white)
    }

    private var controls: some View {
        HStack(spacing: 28) {
            Button {
                ctl.toggleTorch()
            } label: {
                Image(systemName: ctl.torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .liCard(.liButton, radius: 14)
            }
            .disabled(!ctl.hasTorch)

            Button {
                ctl.toggle()
            } label: {
                ZStack {
                    Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                    if ctl.isStreaming {
                        RoundedRectangle(cornerRadius: 8).fill(Color.liStop).frame(width: 34, height: 34)
                    } else {
                        Circle().fill(Color.liAccent).frame(width: 62, height: 62)
                    }
                }
            }
            .disabled(!ctl.cameraReady)

            Button {
                ctl.flipCamera()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .liCard(.liButton, radius: 14)
            }
            .disabled(ctl.isStreaming)

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.title2)
                    .frame(width: 52, height: 52)
                    .liCard(.liButton, radius: 14)
            }
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
    }
}
