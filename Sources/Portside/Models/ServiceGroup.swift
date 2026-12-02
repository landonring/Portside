import Foundation

/// A project's worth of services, as shown in the sidebar.
struct ServiceGroup: Identifiable {
    let id: String
    let title: String
    let isProject: Bool
    let services: [Service]
}

enum ServiceGrouping {
    static let looseKey = "portside.loose"

    static func groups(from services: [Service], grouped: Bool) -> [ServiceGroup] {
        guard grouped else {
            return [
                ServiceGroup(
                    id: looseKey,
                    title: "All services",
                    isProject: false,
                    services: Service.sortedByPort(services)
                )
            ]
        }

        var buckets: [String: [Service]] = [:]
        for service in services {
            let key = service.project?.path ?? looseKey
            buckets[key, default: []].append(service)
        }

        let result: [ServiceGroup] = buckets.map { key, items in
            if key == looseKey {
                return ServiceGroup(
                    id: key,
                    title: "Background",
                    isProject: false,
                    services: Service.sortedByPort(items)
                )
            }
            let project = items.first?.project
            return ServiceGroup(
                id: key,
                title: project?.name ?? (key as NSString).lastPathComponent,
                isProject: true,
                services: Service.sortedByPort(items)
            )
        }

        return result.sorted { left, right in
            if left.isProject != right.isProject { return left.isProject }
            return left.title.localizedCaseInsensitiveCompare(right.title) == .orderedAscending
        }
    }

    static func filterProjects(_ projects: [RunnableProject], query: String) -> [RunnableProject] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return projects }

        return projects.filter { project in
            let haystack = [
                project.name,
                project.path,
                project.kind.label,
                project.command
            ].joined(separator: " ")

            return haystack.localizedCaseInsensitiveContains(trimmed)
        }
    }

    static func filter(_ services: [Service], query: String) -> [Service] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return services }

        return services.filter { service in
            let haystack = [
                service.project?.name ?? "",
                service.project?.path ?? "",
                service.project?.kind.label ?? "",
                service.processName,
                String(service.port),
                service.exePath
            ].joined(separator: " ")

            return haystack.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
