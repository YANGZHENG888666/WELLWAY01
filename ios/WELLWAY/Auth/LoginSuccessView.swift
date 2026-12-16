import SwiftUI

/// 登录成功页：品牌收尾 + 选择预设头像 + 进入主界面。
/// 头像立即写入本机，同时异步同步到云端，网络失败不阻塞进入 App。
struct LoginSuccessView: View {
    @Environment(AuthManager.self) private var auth
    @State private var riderStore = RiderProfileStore.shared
    @State private var selectedAvatar = RiderProfileStore.shared.me.avatar
    /// 云端资料可能晚于本页出现才返回；用户没主动选之前，跟着云端已保存的头像走，
    /// 避免把旧设备上的本地默认值回写覆盖用户头像。
    @State private var hasUserPickedAvatar = false

    var onEnter: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    VStack(spacing: 12) {
                        Image("BrandMarkFull")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 58, height: 55)
                            .accessibilityHidden(true)
                        Text("好路当骑 同行当悉")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundColor(Theme.textPrimary)
                            .multilineTextAlignment(.center)
                        Text("账号已就绪，开始你的骑行")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.textSecondary)
                    }
                    .padding(.top, 24)
                    .motionAppear(delay: 0.05)

                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("选择你的头像")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("之后可在「我的」里随时更换")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        PresetAvatarPicker(selection: selectedAvatar) { style in
                            hasUserPickedAvatar = true
                            selectedAvatar = style
                            RiderProfileStore.shared.me.avatar = style
                        }
                    }
                    .padding(.top, 28)
                    .motionAppear(delay: 0.16)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            }

            Button(action: saveAndEnter) {
                Text("进入 WellWay")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            }
            .buttonStyle(SolidPressStyle())
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(Color.white)
            .motionAppear(delay: 0.35)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.ignoresSafeArea())
        .onChange(of: riderStore.me.avatar) { _, newValue in
            guard !hasUserPickedAvatar else { return }
            selectedAvatar = newValue
        }
        .pageMark(21)
    }

    private func saveAndEnter() {
        let style = selectedAvatar
        RiderProfileStore.shared.me.avatar = style
        Task { await auth.updatePresetAvatar(style) }
        onEnter()
    }
}
