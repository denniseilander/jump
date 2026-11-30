import JumpCore
import SwiftUI

struct EnvironmentsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Environments are global. The code is what you type in the terminal and what Jump writes as env=; aliases are extra search words. Order here is the column order in every client grid.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.jInk2)
                    .frame(maxWidth: 640, alignment: .leading)
                HStack(spacing: 10) {
                    Text("#").frame(width: 28, alignment: .leading)
                    Text("").frame(width: 14)
                    Text("Name").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Code").frame(width: 90, alignment: .leading)
                    Text("Aliases").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Used by").frame(width: 100, alignment: .leading)
                    Text("").frame(width: 56)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.jInk2)
                .padding(.horizontal, 12)
                ForEach(Array(model.catalog.environments.enumerated()), id: \.element.id) { index, env in
                    row(env, index: index)
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }

    private func row(_ env: JumpEnvironment, index: Int) -> some View {
        let selected = model.inspector == .environment(env.id)
        let count = model.catalog.connections(of: env, in: model.connections).count
        return HStack(spacing: 10) {
            Text("\(index + 1)").foregroundStyle(Color.jInk2).frame(width: 28, alignment: .leading)
            EnvDot(env: env, size: 10).frame(width: 14)
            Text(env.name).fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
            Text(env.code).font(.mono(12.5)).frame(width: 90, alignment: .leading)
            Text(env.aliases.joined(separator: ", ")).foregroundStyle(Color.jInk2).frame(maxWidth: .infinity, alignment: .leading)
            Text("\(count) connection\(count == 1 ? "" : "s")").foregroundStyle(Color.jInk2).frame(width: 100, alignment: .leading)
            HStack(spacing: 2) {
                Button { model.moveEnvironment(env.id, by: -1) } label: { Image(systemName: "arrow.up") }
                    .disabled(index == 0)
                    .help("Move up")
                Button { model.moveEnvironment(env.id, by: 1) } label: { Image(systemName: "arrow.down") }
                    .disabled(index == model.catalog.environments.count - 1)
                    .help("Move down")
            }
            
            .frame(width: 56)
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(selected ? Color.jAcc.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.jAcc : Color.hairline))
        .contentShape(Rectangle())
        .onTapGesture { model.inspector = .environment(env.id); model.showInspector = true }
    }
}

struct TagsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let suggestions = model.tagSuggestions()
        let counts = Dictionary(uniqueKeysWithValues: model.catalog.tags.map { ($0.id, model.catalog.connections(of: $0, in: model.connections).count) })
        let tags = model.catalog.tags.sorted { (counts[$0.id] ?? 0, $1.name) > (counts[$1.id] ?? 0, $0.name) }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if !suggestions.isEmpty {
                    SectionLabel(text: "Suggestions")
                    ForEach(suggestions, id: \.typo.id) { suggestion in
                        HStack(spacing: 10) {
                            Text("Possible typo").font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Color.chip, in: RoundedRectangle(cornerRadius: 5))
                            Text("“\(suggestion.typo.name)” looks like “\(suggestion.target.name)” (\(counts[suggestion.typo.id] ?? 0) connection\(counts[suggestion.typo.id] == 1 ? "" : "s")).")
                            Spacer()
                            Button("Keep both") { model.keepBoth(suggestion.typo, suggestion.target) }
                            Button("Merge into \(suggestion.target.name)") { model.mergeTag(suggestion.typo.id, into: suggestion.target.id) }
                                .buttonStyle(.jPrimary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.hairline))
                    }
                }
                HStack(spacing: 10) {
                    Text("Tag").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Search aliases").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Description").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Used by").frame(width: 70, alignment: .trailing)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.jInk2)
                .padding(.horizontal, 10)
                VStack(spacing: 1) {
                    ForEach(tags) { tag in
                        let selected = model.inspector == .tag(tag.id)
                        HStack(spacing: 10) {
                            Text("# \(tag.name)").fontWeight(.semibold).frame(maxWidth: .infinity, alignment: .leading)
                            Text(tag.aliases.isEmpty ? "—" : tag.aliases.joined(separator: ", "))
                                .foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(tag.description ?? "—").foregroundStyle(selected ? .white.opacity(0.85) : Color.jInk2).lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text("\(counts[tag.id] ?? 0)").monospacedDigit().frame(width: 70, alignment: .trailing)
                        }
                        .foregroundStyle(selected ? .white : .primary)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(selected ? Color.jAcc : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                        .onTapGesture { model.inspector = .tag(tag.id); model.showInspector = true }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 900, alignment: .leading)
        }
    }
}

struct IdentitiesView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("Jump only reads file names and public key fingerprints. Private key contents never leave ~/.ssh.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.jInk2)
                HStack(spacing: 10) {
                    Text("Identity file").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Type").frame(width: 90, alignment: .leading)
                    Text("Status").frame(width: 110, alignment: .leading)
                    Text("Used by").frame(width: 110, alignment: .leading)
                    Text("").frame(width: 70)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(Color.jInk2)
                .padding(.horizontal, 10)
                ForEach(model.identities) { identity in
                    let selected = model.inspector == .identity(identity.path)
                    HStack(spacing: 10) {
                        Text(identity.path).font(.mono(12)).frame(maxWidth: .infinity, alignment: .leading)
                        Text(identity.type).foregroundStyle(Color.jInk2).frame(width: 90, alignment: .leading)
                        HStack(spacing: 5) {
                            Circle().fill(identity.exists ? (identity.permissionsTooOpen ? Color.orange : Color.jOk) : Color.jErr).frame(width: 7, height: 7)
                            Text(identity.exists ? (identity.permissionsTooOpen ? "Too open (\(identity.permissions ?? ""))" : "On disk") : "Missing")
                        }
                        .foregroundStyle(identity.exists ? (identity.permissionsTooOpen ? Color.orange : Color.jOk) : Color.jErr)
                        .frame(width: 110, alignment: .leading)
                        Text("\(identity.usedBy.count) connection\(identity.usedBy.count == 1 ? "" : "s")").foregroundStyle(Color.jInk2).frame(width: 110, alignment: .leading)
                        Text(Settings.defaultIdentity == identity.path ? "Default" : "").font(.system(size: 11)).foregroundStyle(Color.jInk2).frame(width: 70)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 38)
                    .background(selected ? Color.jAcc.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                    .onTapGesture { model.inspector = .identity(identity.path); model.showInspector = true }
                }
                if model.identities.isEmpty {
                    ContentUnavailableView("No identities", systemImage: "key", description: Text("No IdentityFile is referenced and no key pairs were found in ~/.ssh."))
                }
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: 860, alignment: .leading)
        }
    }
}
