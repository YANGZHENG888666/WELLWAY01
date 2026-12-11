import SwiftUI

/// App 内统一弹窗(替代系统 alert / confirmationDialog)。
/// Uber Base 语义：居中 Dialog，不是底部 Sheet；圆角 16、内边距 16、
/// 标题到按钮 24、按钮间距 8，最多四个动作，不画分割线。
struct WellwayDialogButton: Identifiable {
    let id = UUID()
    let title: String
    var role: WellwayButtonRole = .primary
    let action: () -> Void
}

private struct WellwayDialogModifier: ViewModifier {
    @Binding var isPresented: Bool
    var title: String
    var message: String?
    var buttons: [WellwayDialogButton]
    var showsCancel: Bool
    var onCancel: (() -> Void)?

    func body(content: Content) -> some View {
        // 用透明全屏呈现而不是 overlay：TabView 的浮动 Tab 栏绘制在页面内容之上，
        // 页面内 overlay 出来的面板会被 Tab 栏压住。
        content.fullScreenCover(isPresented: $isPresented) {
            WellwayDialogPanel(
                isPresented: $isPresented,
                title: title,
                message: message,
                buttons: buttons,
                showsCancel: showsCancel,
                onCancel: onCancel
            )
            .presentationBackground(.clear)
        }
    }
}

private struct WellwayDialogPanel: View {
    @Binding var isPresented: Bool
    var title: String
    var message: String?
    var buttons: [WellwayDialogButton]
    var showsCancel: Bool
    var onCancel: (() -> Void)?

    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
                .onTapGesture { dismiss() }

            panel
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.96)
        }
        .onAppear {
            withAnimation(reduceMotion ? Motion.instant : Motion.standard) {
                appeared = true
            }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)

            if let message, !message.isEmpty {
                Text(message)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            VStack(spacing: 8) {
                ForEach(filledButtons) { button in
                    Button {
                        dismiss()
                        button.action()
                    } label: {
                        Text(button.title)
                            .font(.system(size: 16, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                    }
                    .buttonStyle(WellwayButtonStyle(button.role, size: .large))
                }

                ForEach(textButtons) { button in
                    Button {
                        dismiss()
                        button.action()
                    } label: {
                        Text(button.title)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                }

                if showsCancel {
                    Button {
                        dismiss()
                        onCancel?()
                    } label: {
                        Text("取消")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
                }
            }
            .padding(.top, 24)
        }
        .padding(20)
        .frame(maxWidth: 360)
        .background {
            RoundedRectangle(cornerRadius: Radius.dialog, style: .continuous)
                .fill(Color.white)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.dialog, style: .continuous)
                .stroke(Theme.separator.opacity(0.6), lineWidth: 0.5)
        }
        .padding(.horizontal, 32)
        .shadow(color: .black.opacity(0.12), radius: 28, y: 12)
    }

    /// 只在“单按钮”时把 plain 提升成主行动；
    /// 多按钮时 plain / tertiary 走底部文字行，避免一屏三个实心块。
    private var isSingleButton: Bool { buttons.count == 1 }

    private var filledButtons: [WellwayDialogButton] {
        let filled = isSingleButton
            ? buttons
            : buttons.filter { $0.role != .plain && $0.role != .tertiary }
        return filled.sorted { rank($0.role) < rank($1.role) }
    }

    private var textButtons: [WellwayDialogButton] {
        guard !isSingleButton else { return [] }
        return buttons
            .filter { $0.role == .plain || $0.role == .tertiary }
            .filter { $0.title != "取消" }
    }

    private func rank(_ role: WellwayButtonRole) -> Int {
        switch role {
        case .destructive: return 0
        case .secondary, .onDarkSecondary: return 1
        case .primary, .onDarkPrimary: return 2
        case .tertiary, .plain: return 3
        }
    }

    private func dismiss() {
        withAnimation(Motion.standard) { appeared = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.01 : 0.18)) {
            isPresented = false
        }
    }
}

extension View {
    /// App 内统一弹窗(替代系统 alert / confirmationDialog)。
    /// `buttons` 为空时显示一个「确定」按钮。
    func wellwayDialog(
        isPresented: Binding<Bool>,
        title: String,
        message: String? = nil,
        buttons: [WellwayDialogButton],
        onCancel: (() -> Void)? = nil
    ) -> some View {
        modifier(
            WellwayDialogModifier(
                isPresented: isPresented,
                title: title,
                message: message,
                buttons: buttons.isEmpty
                    ? [WellwayDialogButton(title: "确定", role: .primary, action: {})]
                    : buttons,
                showsCancel: showsImplicitCancel(for: buttons),
                onCancel: onCancel
            )
        )
    }
}

/// 弹窗按钮已经包含「取消 / 暂时跳过」等收尾动作时，不再追加默认取消；
/// 只有一个确认类按钮的提示框也不需要取消。
private func showsImplicitCancel(for buttons: [WellwayDialogButton]) -> Bool {
    guard !buttons.isEmpty else { return false }
    let dismissive: Set<String> = ["取消", "暂时跳过", "稍后", "稍后再说"]
    if buttons.contains(where: { dismissive.contains($0.title) }) { return false }
    if buttons.count == 1, ["知道了", "好的", "确定"].contains(buttons[0].title) { return false }
    return true
}

/// 带输入框的 App 内弹窗(替代系统 TextField alert,用于重命名/修改昵称)
private struct WellwayPromptModifier: ViewModifier {
    @Binding var isPresented: Bool
    var title: String
    var placeholder: String
    @Binding var text: String
    var confirmTitle: String
    var onConfirm: () -> Void

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $isPresented) {
            WellwayPromptPanel(
                isPresented: $isPresented,
                title: title,
                placeholder: placeholder,
                text: $text,
                confirmTitle: confirmTitle,
                onConfirm: onConfirm
            )
            .presentationBackground(.clear)
        }
    }
}

/// 面板必须独占一个视图：`FocusState` 声明在呈现方时，跨
/// `fullScreenCover` 边界设置不会生效，键盘不会自动弹出。
private struct WellwayPromptPanel: View {
    @Binding var isPresented: Bool
    var title: String
    var placeholder: String
    @Binding var text: String
    var confirmTitle: String
    var onConfirm: () -> Void

    /// 弹窗唯一目的就是改名：出现即聚焦，省掉一次点击。
    @FocusState private var fieldFocused: Bool
    @State private var didAutoFocus = false
    @State private var appeared = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .opacity(appeared ? 1 : 0)
                .onTapGesture { dismiss() }

            panel
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared ? 1 : 0.96)
        }
        .onAppear {
            withAnimation(Motion.standard) { appeared = true }
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Theme.textPrimary)

            TextField(placeholder, text: $text)
                .focused($fieldFocused)
                .font(.system(size: 15))
                .padding(.horizontal, 14)
                .frame(height: 52)
                .background(Theme.lightField)
                .clipShape(RoundedRectangle(cornerRadius: Radius.field, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Radius.field, style: .continuous)
                        .stroke(fieldFocused ? Theme.textPrimary.opacity(0.4) : Color.clear, lineWidth: 1)
                }
                .padding(.top, 20)

            VStack(spacing: 8) {
                Button {
                    dismiss()
                    onConfirm()
                } label: {
                    Text(confirmTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                }
                .buttonStyle(WellwayButtonStyle(.primary, size: .large))

                Button {
                    dismiss()
                } label: {
                    Text("取消")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(IconPressStyle(pressedOpacity: 0.5))
            }
            .padding(.top, 24)
        }
        .padding(20)
        .frame(maxWidth: 360)
        .background {
            RoundedRectangle(cornerRadius: Radius.dialog, style: .continuous)
                .fill(Color.white)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Radius.dialog, style: .continuous)
                .stroke(Theme.separator.opacity(0.6), lineWidth: 0.5)
        }
        .padding(.horizontal, 32)
        .shadow(color: .black.opacity(0.12), radius: 28, y: 12)
        .task {
            guard !didAutoFocus else { return }
            didAutoFocus = true
            try? await Task.sleep(for: .milliseconds(420))
            fieldFocused = true
        }
    }

    private func dismiss() {
        withAnimation(Motion.standard) { appeared = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            isPresented = false
        }
    }
}

extension View {
    /// 带输入框的 App 内弹窗(替代系统 TextField alert)
    func wellwayPrompt(
        isPresented: Binding<Bool>,
        title: String,
        placeholder: String,
        text: Binding<String>,
        confirmTitle: String = "保存",
        onConfirm: @escaping () -> Void
    ) -> some View {
        modifier(
            WellwayPromptModifier(
                isPresented: isPresented,
                title: title,
                placeholder: placeholder,
                text: text,
                confirmTitle: confirmTitle,
                onConfirm: onConfirm
            )
        )
    }
}
