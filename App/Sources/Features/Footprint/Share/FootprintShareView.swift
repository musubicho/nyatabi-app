import SwiftUI

struct FootprintShareView: View {
    @Bindable var model: FootprintShareModel
    var onShare: () -> Void
    var onUpgrade: () -> Void
    @State private var billing = BillingModel.shared

    private var pro: Bool { billing.isPro }
    private var renderKey: String { "\(model.options.hashValue)|\(pro)|\(model.sceneRevision)" }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: Spacing.l) {
                    preview
                    controls
                }
                .padding(Spacing.l)
            }
            Button(action: onShare) {
                Label { Text("Share") } icon: { Image(musubiGlyph: "square.and.arrow.up", side: 17) }
                    .font(.body.weight(.semibold)).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .disabled(!model.canShare)
            .padding(.horizontal, Spacing.l)
            .padding(.bottom, Spacing.s)
            .accessibilityIdentifier("share-card-share")
        }
        .background(Color.pageBackground)
        .task(id: model.includeEveryday) { await model.loadScene() }
        .task(id: renderKey) { await model.render() }
        .onChange(of: pro) { if !pro { model.options.credit = true } }
    }

    private var preview: some View {
        Group {
            if let image = model.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            } else if model.scene?.isEmpty == true {
                ContentUnavailableView {
                    Image("state-footprint").resizable().scaledToFit().frame(width: 120, height: 120).accessibilityHidden(true)
                    Text("No footprint here yet").font(.system(.title2, design: .rounded, weight: .bold))
                } description: {
                    Text("Footprint recorded in this period will show up here.")
                }
                .frame(maxWidth: .infinity, minHeight: 320)
                .accessibilityIdentifier("share-card-empty")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 320)
            }
        }
        .frame(maxHeight: 440)
        .accessibilityIdentifier("share-card-preview")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Picker(selection: $model.options.aspect) {
                ForEach(FootprintShareAspect.allCases) { Text($0.title).tag($0) }
            } label: {
                Text("Size")
            }
            .pickerStyle(.segmented)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.s) {
                    ForEach(model.scene?.bases ?? [.coastline]) { base in baseButton(base) }
                }
            }
            if model.options.base == .contours && model.terrainUnavailable {
                Text("Contours need a connection. Showing the coastline for now.").font(.footnote).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                Toggle("Hide home and private places", isOn: $model.options.hidePrivate).padding(.vertical, Spacing.s)
                Divider()
                Toggle("Trim the ends of each route", isOn: $model.options.trimEnds).padding(.vertical, Spacing.s)
                if model.isRange {
                    Divider()
                    Toggle("Include everyday", isOn: $model.includeEveryday).padding(.vertical, Spacing.s)
                }
                Divider()
                Toggle(isOn: Binding(get: { model.options.credit || !pro }, set: { show in
                    if pro { model.options.credit = show } else if !show { onUpgrade() }
                })) {
                    Text("Show “Made with \(Brand.name)”")
                }
                .padding(.vertical, Spacing.s)
            }
            .padding(.horizontal, Spacing.m)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        }
    }

    private func baseButton(_ base: FootprintShareBase) -> some View {
        let locked = base.isPro && !pro
        let selected = model.options.base == base
        return Button {
            if locked { onUpgrade() } else { model.options.base = base }
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(musubiGlyph: base.symbol, side: 15)
                Text(base.title)
                if locked { Image(musubiGlyph: "lock", side: 11) }
            }
        }
        .buttonStyle(.capsule(selected ? .primary : .neutral))
        .controlSize(.small)
        .accessibilityIdentifier("share-base-\(base.rawValue)")
    }
}
