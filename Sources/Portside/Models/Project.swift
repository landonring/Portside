import Foundation

/// The kind of project a directory holds, inferred from its manifest files.
enum ProjectKind: String, CaseIterable {
    case next
    case nuxt
    case vite
    case astro
    case svelte
    case reactScripts
    case expo
    case node
    case deno
    case rust
    case python
    case go
    case ruby
    case swift
    case java
    case php
    case gitRepo
    case unknown

    var label: String {
        switch self {
        case .next: return "Next.js"
        case .nuxt: return "Nuxt"
        case .vite: return "Vite"
        case .astro: return "Astro"
        case .svelte: return "Svelte"
        case .reactScripts: return "React"
        case .expo: return "Expo"
        case .node: return "Node"
        case .deno: return "Deno"
        case .rust: return "Rust"
        case .python: return "Python"
        case .go: return "Go"
        case .ruby: return "Ruby"
        case .swift: return "Swift"
        case .java: return "Java"
        case .php: return "PHP"
        case .gitRepo: return "Git repo"
        case .unknown: return "Unknown"
        }
    }

    var symbolName: String {
        switch self {
        case .next, .nuxt, .vite, .astro, .svelte, .reactScripts, .expo, .node, .deno:
            return "chevron.left.forwardslash.chevron.right"
        case .rust: return "gearshape.2"
        case .python: return "terminal"
        case .go: return "hare"
        case .ruby: return "diamond"
        case .swift: return "swift"
        case .java: return "cup.and.saucer"
        case .php: return "elephant"
        case .gitRepo: return "arrow.triangle.branch"
        case .unknown: return "questionmark.square.dashed"
        }
    }
}

/// A directory that looks like a project, plus how we identified it.
struct Project: Hashable {
    let path: String
    let name: String
    let kind: ProjectKind

    var displayPath: String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
