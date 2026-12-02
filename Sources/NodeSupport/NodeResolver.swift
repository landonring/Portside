import Foundation

/// Answers one question in one place: which Node runs this project?
///
/// The pre-start check and the repair offer both go through here, so they can
/// never disagree about what is available — a disagreement is how a project ends
/// up failing with no prompt because *some* installed runtime happened to
/// satisfy the version it asked for without ever being used.
public enum NodeResolver {
    public enum Choice: Equatable {
        /// Use the Node already on the Mac.
        case system
        /// Use a Portside-managed runtime.
        case runtime(NodeRuntime)
        /// Nothing installed satisfies the requirement.
        case install
    }

    /// - Parameters:
    ///   - requirement: the range the project asks for, or nil when it never
    ///     said (the failure path then supplies one).
    ///   - requiresNode: the project's command is npm/pnpm/yarn/npx/node, so it
    ///     cannot run at all without a Node binary.
    ///   - assigned: the runtime previously chosen for this project, if any.
    ///   - installed: managed runtimes, newest first.
    ///   - system: the version `node --version` reports, if Node is installed.
    public static func choose(
        requirement: VersionRange?,
        requiresNode: Bool,
        assigned: NodeRuntime?,
        installed: [NodeRuntime],
        system: SemanticVersion?
    ) -> Choice {
        guard let requirement else {
            // Without a declared version there is nothing to compare, so only a
            // runtime chosen deliberately for this project is used — unless
            // there is no Node at all, in which case the command cannot start.
            if let assigned { return .runtime(assigned) }
            if requiresNode, system == nil {
                if let managed = installed.first { return .runtime(managed) }
                return .install
            }
            return .system
        }

        if let assigned, requirement.contains(assigned.version) {
            return .runtime(assigned)
        }
        if let managed = installed.first(where: { requirement.contains($0.version) }) {
            return .runtime(managed)
        }
        if let system, requirement.contains(system) {
            return .system
        }
        return .install
    }
}
