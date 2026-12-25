import SwiftUI

/// 可选远程控制。默认关闭；iOS 本地到额/屏蔽不依赖本页，设备能力写清“非 VPN 断网”。
struct GuardRemoteSettingsView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("启用 Pi 远程控制（留空/关闭仍独立运行）", isOn: Binding(get: { model.remoteRefreshNeeded }, set: { model.setRemoteLoop($0) }))
                TextField("Pi URL：https://你的节点.ts.net:8443", text: $model.remoteBaseURL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("Pi 配对令牌", text: $model.remoteToken)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("保存连接设置") { model.saveRemoteSettings() }
                Button("立即刷新远程状态") { model.refreshRemoteOnce() }
                if model.remoteBusy { ProgressView().accessibilityLabel("正在与已配置的远程服务通讯") }
            } header: { Text("可选：Pi 控制中继") } footer: {
                Text("可留空。iOS 到额照常，Pi 离线只影响远程。这里的视频断网/游戏断网只执行屏幕时间屏蔽，不会关闭抖音/游戏的网络，也不会触发安卓式 VPN。允许第三方日志查看的配对服务，勿在公共场所启用。网页的安卓断网按钮与 iOS 按钮不是同一种动作。")
            }

            Section {
                Text(model.remoteCommandStatus.isEmpty ? "还没有执行远程操作" : model.remoteCommandStatus)
                    .accessibilityIdentifier("guard-remote-status")
                // 本地操作先确认 Shield 真实应用，不向 Pi 伪造“按 App 断网成功”的 ACK。
                Button("屏幕时间：屏蔽视频/视频号") { Task { await model.requestRemoteAction("youtube_block") } }
                Button("屏幕时间：屏蔽游戏") { Task { await model.requestRemoteAction("game_block") } }
                Button("临时放行屏幕时间") { Task { await model.requestRemoteAction("unlock") } }
                    .disabled(model.remoteBusy)
                    .accessibilityIdentifier("guard-remote-unlock")
            } header: { Text("只控制 iOS 屏幕时间（不是网络断网）") }

            Section {
                Toggle("仅在 iPhone 上中继受控安卓（非 iOS 本地联网）", isOn: $model.companionPaired)
                TextField("受控安卓手机地址，例如 192.168.31.219", text: $model.companionHost)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("受控安卓端口 1024–65535", text: $model.companionPort)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.numberPad)
                SecureField("受控安卓一次性配对密码", text: $model.companionPassword)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("保存连接设置") { model.saveRemoteSettings() }
                Button("手动同步安卓状态/指令") { Task { await model.refreshCompanionOnce() } }
            } header: { Text("可选：受控安卓执行（需先在同一 Wi-Fi 的安卓软件配对）") } footer: {
                Text("此选项把 iPhone 当遥控器的入口，不是让 iPhone 具备安卓式断网。安卓独立运行并执行 VPN/遮罩，iOS 不接管其权限、无安卓用量就显示等待。打开后的安卓端仅接收已配对会话，其他设备拒绝；请勿在无密码 Wi‑Fi 开启。")
            }
        }
        .navigationTitle("远程控制与外部执行")
    }
}
