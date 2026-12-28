import Foundation

// A projection of the monitoring snapshot. The full project index is separate.
package struct ChatChoices {
  package let active, recent: [Record]

  package init(_ rows: [Record], current: String?, running: [URL: RunningChat], quiet: Set<URL>) {
    let live = rows.filter { running[$0.url] != nil }
    let roots = Set(live.filter { !$0.isAttached }.map(\.id))
    let children = Dictionary(grouping: live.filter(\.isAttached), by: \.parentID)
    active = live.flatMap { row -> [Record] in
      if let parent = row.parentID { return roots.contains(parent) ? [] : [row] }
      return [row] + (children[row.id] ?? [])
    }
    let idle = rows.filter { running[$0.url] == nil }
    let main = idle.filter { !$0.isAttached && !$0.isAgent && $0.id != current }
    let selected = idle.filter { $0.id == current }
    let others = main.filter { quiet.contains($0.url) } + main.filter { !quiet.contains($0.url) }
    // A pinned side chat stays reachable without taking an ordinary chat's slot.
    recent = selected + others.prefix(selected.first?.isAttached == false ? 4 : 5)
  }
}
