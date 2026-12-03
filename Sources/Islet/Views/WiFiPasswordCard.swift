import SwiftUI

/// What's typed in the Wi-Fi password card (2.0), and how its join is going.
@MainActor @Observable
final class WiFiPasswordPrompt {
    let network: WiFiNetwork
    var username = ""
    var password = ""
    var showPassword = false
    var joining = false
    /// The last join's message ("Couldn't join. Check the password.").
    var error: String?
    /// Failed joins so far: each one shakes the field.
    var failures = 0

    init(network: WiFiNetwork) { self.network = network }

    var isEmpty: Bool { username.isEmpty && password.isEmpty }
    var ready: Bool { !password.isEmpty && (!network.enterprise || !username.isEmpty) }
}

/// A join that needed the password, hovered: a card under the notch that takes it (2.0). "Join “Name”", the field
/// (a Username one above it for Enterprise networks) and Join, then a footer with the join's state and Cancel. Return
/// joins, Esc cancels; a wrong password shakes the field and keeps the card open.
struct WiFiPasswordCard: View {
    let store: IslandStore
    @Bindable var prompt: WiFiPasswordPrompt
    @FocusState private var focus: Field?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Field { case username, password }

    var body: some View {
        let nh = store.geometry?.height ?? 34
        let enterprise = prompt.network.enterprise
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "wifi").font(.system(size: 12, weight: .semibold)).foregroundStyle(IsletColor.label)
                (Text(enterprise ? "Sign in to “\(prompt.network.ssid)”" : "Join “\(prompt.network.ssid)”")
                    .foregroundStyle(IsletColor.label)
                 + Text(enterprise ? "  Enterprise" : "  Needs a password").foregroundStyle(IsletColor.secondary)
                    .font(IsletFont.body))
                    .font(IsletFont.headline).lineLimit(1).truncationMode(.middle)
            }
            HStack(alignment: .bottom, spacing: 8) {
                VStack(spacing: 6) {
                    if enterprise {
                        TextField("Username", text: $prompt.username)
                            .textContentType(.username).autocorrectionDisabled()
                            .focused($focus, equals: .username)
                            .onSubmit { focus = .password }
                            .modifier(PasswordFieldLook(focused: focus == .username))
                    }
                    HStack(spacing: 0) {
                        Group {
                            if prompt.showPassword { TextField("Password", text: $prompt.password).autocorrectionDisabled() }
                            else { SecureField("Password", text: $prompt.password) }
                        }
                        .textContentType(.password)
                        .focused($focus, equals: .password)
                        .onSubmit { store.submitPassword() }
                        Button { prompt.showPassword.toggle(); focus = .password } label: {
                            Image(systemName: prompt.showPassword ? "eye.slash" : "eye").font(.system(size: 11, weight: .medium))
                                .foregroundStyle(IsletColor.secondary).frame(width: 26, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.isletPress).help(prompt.showPassword ? "Hide the password" : "Show the password")
                    }
                    .modifier(PasswordFieldLook(focused: focus == .password, trailing: 0))
                    .modifier(Shake(amount: reduceMotion ? 0 : 6, shakes: CGFloat(prompt.failures)))
                    .animation(reduceMotion ? nil : .linear(duration: 0.4), value: prompt.failures)
                }
                Button { store.submitPassword() } label: {
                    ZStack {
                        Text("Join").opacity(prompt.joining ? 0 : 1)
                        if prompt.joining { ProgressView().controlSize(.small).scaleEffect(0.7).tint(.white) }
                    }
                    .font(IsletFont.body.weight(.semibold)).foregroundStyle(Color.white)
                    .padding(.horizontal, 14).frame(height: 28)
                    .background(Capsule().fill(IsletColor.blue))
                    .opacity(prompt.ready || prompt.joining ? 1 : 0.4)
                    .contentShape(Capsule())
                }
                .buttonStyle(.isletPress)
                .disabled(!prompt.ready || prompt.joining)
            }
            HStack(spacing: 8) {
                Text(footer).font(IsletFont.caption).fontWeight(prompt.error == nil ? .medium : .semibold)
                    .foregroundStyle(prompt.error == nil ? IsletColor.tertiary : IsletColor.redText)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: footer)
                Spacer(minLength: 4)
                Button { store.cancelPasswordPrompt() } label: {
                    Text("Cancel").font(IsletFont.caption).fontWeight(.semibold).foregroundStyle(IsletColor.label)
                        .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(IsletColor.fill)).contentShape(Capsule())
                }
                .buttonStyle(.isletPress)
            }
        }
        .padding(.horizontal, 16).padding(.top, 11)
        .frame(width: CGFloat(IslandLayout.passwordCardWidth),
               height: CGFloat(IslandLayout.passwordCardHeight + (enterprise ? IslandLayout.passwordCardUsernameRow : 0)),
               alignment: .top)
        .padding(.top, nh)
        .frame(maxHeight: .infinity, alignment: .top)
        .task {
            // Once the card has opened, the field takes the keys.
            try? await Task.sleep(for: .milliseconds(250))
            focus = enterprise ? .username : .password
        }
        .onChange(of: prompt.failures) { focus = .password }
    }

    private var footer: String {
        if let e = prompt.error { return e }
        if prompt.joining { return "Joining \(prompt.network.ssid)…" }
        return "Return to join · Esc to cancel"
    }
}

/// The card's fields: a rounded fill, a blue ring while it has the cursor.
private struct PasswordFieldLook: ViewModifier {
    let focused: Bool
    var trailing: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 13, weight: .medium)).foregroundStyle(IsletColor.label)
            .padding(.leading, 10).padding(.trailing, trailing)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(IsletColor.fillHover))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(IsletColor.blue.opacity(focused ? 0.8 : 0), lineWidth: 2))
            .animation(.easeOut(duration: 0.15), value: focused)
    }
}

/// A wrong password: the field shakes side to side, once per failure.
private struct Shake: GeometryEffect {
    var amount: CGFloat
    var shakes: CGFloat
    var animatableData: CGFloat {
        get { shakes }
        set { shakes = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let decay = 1 - (shakes - shakes.rounded(.down))
        return ProjectionTransform(CGAffineTransform(translationX: amount * decay * sin(shakes * .pi * 4), y: 0))
    }
}
