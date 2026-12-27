import SwiftUI
import TokenBarCore

/// Today's local usage and the most relevant subscription windows in Overview.
struct QuotaSummaryLine: View {
    @Environment(\.colorScheme) private var scheme
    private var warning: Color {
        scheme == .dark ? .orange : Color(hex: "#923B00")
    }

    let summary: QuotaSummary?
    /// False until the first quota fetch settles.
    var attempted = true
    /// Today's totals, or nil on a day with no recorded usage yet.
    var today: (tokens: Int64, cost: Double)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PanelDivider()
                .padding(.bottom, 2)

            if let today {
                todayRow(tokens: today.tokens, cost: today.cost)
            }
            if let summary {
                tightestRow(summary)
                if let burning = summary.burning {
                    burnRow(burning)
                } else if summary.otherWindows > 0, summary.paceCheckedWindows > 0 {
                    // The fold can omit unmeasurable windows, so this applies
                    // only to windows it actually checked.
                    HStack(spacing: 8) {
                        Image(systemName: "gauge.with.dots.needle.50percent")
                            .frame(width: 18)
                            .accessibilityHidden(true)
                        Text("Every measured window is under its expected pace")
                    }
                    .font(NativeDesign.detailFont)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Pace"))
                    .accessibilityValue(Text("Every measured window is under its expected pace"))
                }
            } else if attempted {
                Text("No subscription is reporting a usage window right now.")
                    .font(NativeDesign.detailFont)
                    .foregroundStyle(.secondary)
            } else {
                LoadingLine(title: "Checking agent limits…")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func todayRow(tokens: Int64, cost: Double) -> some View {
        let count = Format.tokens(tokens: tokens, cost: cost)
        let amount = Format.money(tokens: tokens, cost: cost)
        let details = "%@ tokens".localized(count) + " · " + amount

        return HStack(alignment: .firstTextBaseline) {
            Text("Today")
                .font(NativeDesign.sectionFont)
            Spacer(minLength: 8)
            Text(verbatim: "\(count) · \(amount)")
                .font(NativeDesign.bodyFont.weight(.semibold).monospacedDigit())
                .multilineTextAlignment(.trailing)
        }
        .contentShape(Rectangle())
        .help(details)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Today"))
        .accessibilityValue(Text(verbatim: details))
    }

    /// Include the account in the headline so two subscriptions for the same
    /// client can still be distinguished.
    static func tightestName(_ summary: QuotaSummary) -> String {
        let style = ClientRegistry.style(summary.tightestClient)
        let account = AccountIdentity(
            clientId: summary.tightestClient, accountKey: summary.tightestAccountKey
        ).accountLabel
        return [style.displayName, account].compactMap(\.self).joined(separator: " ")
    }

    private func tightestRow(_ summary: QuotaSummary) -> some View {
        let name = Self.tightestName(summary)
        let status = "%lld%% left".localized(Int(summary.remainingPercent.rounded()))
        let reset = summary.resetsAt.flatMap { UsagePace.resetText(for: $0) }
        let others = summary.otherWindows > 0 ? othersText(summary) : nil
        let tint: Color = switch QuotaColorLevel(remaining: summary.remainingPercent) {
        case .normal: .tokenBarAccent
        case .warning: warning
        case .critical: .red
        }
        return quotaRow(
            client: summary.tightestClient,
            name: name,
            role: "Tightest",
            status: status,
            tint: tint,
            details: [summary.tightestLabel.localized, reset, others])
    }

    /// Use the same account-qualified headline for the pace warning.
    static func burnName(_ burning: BurnWarning) -> String {
        let style = ClientRegistry.style(burning.clientId)
        let account = AccountIdentity(
            clientId: burning.clientId, accountKey: burning.accountKey
        ).accountLabel
        return [style.displayName, account].compactMap(\.self).joined(separator: " ")
    }

    private func burnRow(_ burning: BurnWarning) -> some View {
        quotaRow(
            client: burning.clientId,
            name: Self.burnName(burning),
            role: "Burning fastest",
            status: "%lld%% ahead of pace".localized(Int(burning.aheadPercent.rounded())),
            tint: warning,
            details: [burning.label.localized, burning.riskText ?? burning.etaText])
    }

    private func quotaRow(
        client: String, name: String, role: String, status: String, tint: Color, details: [String?]
    ) -> some View {
        let title = role.localized + " · " + name
        let detailText = details.compactMap { $0 }.joined(separator: "\n")

        return HStack(spacing: 8) {
            AgentIconView(clientId: client, size: 18)
                .accessibilityHidden(true)
            Text(verbatim: name)
                .font(NativeDesign.bodyFont.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(verbatim: status)
                .font(NativeDesign.bodyFont.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
                .layoutPriority(1)
        }
        .frame(minHeight: 20)
        .contentShape(Rectangle())
        .help([title, status, detailText].joined(separator: "\n"))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: status))
        .accessibilityHint(Text(verbatim: detailText))
    }

    private func othersText(_ summary: QuotaSummary) -> String {
        if summary.allOthersComfortable {
            return "%lld other windows, all above %lld%%".localized(
                summary.otherWindows, Int(QuotaSummaryFold.comfortablePercent))
        }
        return "%lld of %lld other windows are below %lld%%".localized(
            summary.otherWindows - summary.othersComfortable,
            summary.otherWindows,
            Int(QuotaSummaryFold.comfortablePercent))
    }
}
