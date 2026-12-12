import SwiftUI

/// Primary lenses and their overflow share a single glass navigation surface.
struct ViewSwitch: View {
    @Binding var active: AppView
    let views: [AppView]

    @Namespace private var thumb

    var body: some View {
        let primary = views.prefix(3)
        let overflow = views.dropFirst(3)
        HStack(spacing: 2) {
            ForEach(primary, id: \.self) { view in
                Button {
                    active = view
                } label: {
                    Text(view.label)
                        .font(active == view ? NativeDesign.bodyFont.weight(.semibold) : NativeDesign.bodyFont)
                        .foregroundStyle(Color.primary.opacity(active == view ? 1 : 0.75))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .modifier(SelectionBackground(
                            isSelected: active == view, shape: Capsule(), namespace: thumb))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active == view ? .isSelected : [])
            }
            if !overflow.isEmpty {
                overflowMenu(overflow)
            }
        }
        .padding(3)
        .navigationGlass(cornerRadius: 19)
        .panelSelectionSlide(active)
    }

    private func overflowMenu(_ overflow: ArraySlice<AppView>) -> some View {
        let selected = overflow.contains(active)
        return Menu {
            ForEach(overflow, id: \.self) { view in
                Button {
                    active = view
                } label: {
                    if active == view {
                        Label(view.label, systemImage: "checkmark")
                    } else {
                        Text(view.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                if selected {
                    Text(active.label)
                        .font(NativeDesign.bodyFont.weight(.semibold))
                        .lineLimit(1)
                }
                Image(systemName: "ellipsis")
                    .font(NativeDesign.bodyFont.weight(.semibold))
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, 8)
            .frame(minWidth: 34, minHeight: 32)
            .modifier(SelectionBackground(
                isSelected: selected, shape: Capsule(), namespace: thumb))
            .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More")
        .accessibilityValue(selected ? active.label : "")
        .help("More")
    }
}
