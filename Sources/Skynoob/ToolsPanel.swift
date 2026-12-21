import Agent
import AppKit

@MainActor final class ToolsPanel {
    func edit(_ file: Workspace.File?, in memory: SessionMemory) {
        let storage = memory.temporary ? "Temporary · held in memory only." : "Encrypted in this session on this Mac."
        let dialog = HaloDialog(file == nil ? "New session file" : "Edit session file", detail: storage + " The selected model can read this text.",
                                symbol: "doc.text", action: "Save", width: 380)
        let name = dialog.field("Session file name", placeholder: "notes/draft.txt", value: file?.name ?? "")
        name.isEditable = file == nil; name.isSelectable = true
        if file != nil { name.textColor = HaloInk.secondary }
        dialog.caption("Contents")
        guard let editor = dialog.text(file?.text ?? "", height: 190, label: "File contents") else { return }
        dialog.first = file == nil ? name : editor
        let selected = memory.selected
        dialog.run {
            guard memory.selected == selected else { throw Issue("Session changed. Reopen the editor.") }
            try memory.editFile(["op": "write", "name": name.stringValue, "revision": file?.revision ?? 0, "text": editor.string])
        }
    }
}
