import Foundation
import UniformTypeIdentifiers

/// `"finder"` in gizmo.json: a Quick Action in Finder's right-click menu for the gizmo, kept in
/// ~/Library/Services as "Gizmate - <name>.workflow". It hands the picked files to the gizmo through
/// gizmate://run/<id>?files=…, which `finderSelection()` then returns. Gizmate writes and removes
/// them; the person never edits one.
enum FinderActions {
    static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Services")
    static let prefix = "Gizmate - "

    /// Makes ~/Library/Services hold exactly the Quick Actions these gizmos ask for.
    static func sync(_ gizmos: [WebGizmo]) {
        let manager = FileManager.default
        var wanted: [String: (gizmo: WebGizmo, types: [String])] = [:]
        for gizmo in gizmos where !gizmo.finder.isEmpty {
            wanted[prefix + gizmo.name.replacingOccurrences(of: "/", with: "-") + ".workflow"] = (gizmo, gizmo.finder)
        }
        var changed = false
        for name in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(prefix) && wanted[name] == nil {
            try? manager.removeItem(at: folder.appending(path: name))
            changed = true
        }
        for (name, entry) in wanted {
            let contents = folder.appending(path: name).appending(path: "Contents")
            let document = documentXML(entry.gizmo).data(using: .utf8)!
            let info = try? PropertyListSerialization.data(fromPropertyList: infoPlist(entry.gizmo, types: entry.types), format: .xml, options: 0)
            if (try? Data(contentsOf: contents.appending(path: "document.wflow"))) == document,
               (try? Data(contentsOf: contents.appending(path: "Info.plist"))) == info { continue }
            try? manager.createDirectory(at: contents, withIntermediateDirectories: true)
            try? document.write(to: contents.appending(path: "document.wflow"))
            try? info?.write(to: contents.appending(path: "Info.plist"))
            changed = true
        }
        if changed {
            // The Services menu is cached; this makes Finder see the change now rather than after a log out.
            let refresh = Process()
            refresh.executableURL = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
            refresh.arguments = ["-update"]
            try? refresh.run()
        }
    }

    private static func infoPlist(_ gizmo: WebGizmo, types: [String]) -> [String: Any] {
        let identifiers = types == ["*"] ? ["public.item"] : types.map { UTTypeIdentifier($0) }
        return ["CFBundleIdentifier": "com.gizmate.service.\(gizmo.id)", "CFBundleName": gizmo.name,
                "NSServices": [["NSMenuItem": ["default": gizmo.name], "NSMessage": "runWorkflowAsService",
                                "NSRequiredContext": ["NSApplicationIdentifier": "com.apple.finder"],
                                "NSSendFileTypes": identifiers]]]
    }

    private static func UTTypeIdentifier(_ type: String) -> String {
        type.contains(".") && !type.hasPrefix(".") ? type : (UTType(filenameExtension: type.trimmingCharacters(in: ["."]))?.identifier ?? "public.item")
    }

    private static func documentXML(_ gizmo: WebGizmo) -> String {
        let command = """
        # Gizmate: hands the files picked in Finder to the \(gizmo.name) gizmo, one path a line, percent-encoded.
        files=$(/usr/bin/perl -e '$_ = join("\\n", @ARGV); s/([^A-Za-z0-9_.~\\/-])/sprintf("%%%02X", ord($1))/ge; print' -- "$@")
        /usr/bin/open -g "gizmate://run/\(gizmo.id)?files=$files"
        """
        let escaped = command.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return template.replacingOccurrences(of: "__COMMAND__", with: escaped)
    }

    /// An Automator "Run Shell Script" Quick Action that takes files in Finder, arguments passed as "$@".
    private static let template = #"""
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AMApplicationBuild</key>
	<string>534</string>
	<key>AMApplicationVersion</key>
	<string>2.10</string>
	<key>AMDocumentVersion</key>
	<string>2</string>
	<key>actions</key>
	<array>
		<dict>
			<key>action</key>
			<dict>
				<key>AMAccepts</key>
				<dict>
					<key>Container</key>
					<string>List</string>
					<key>Optional</key>
					<true/>
					<key>Types</key>
					<array>
						<string>com.apple.cocoa.string</string>
					</array>
				</dict>
				<key>AMActionVersion</key>
				<string>2.0.3</string>
				<key>AMApplication</key>
				<array>
					<string>Automator</string>
				</array>
				<key>AMParameterProperties</key>
				<dict>
					<key>COMMAND_STRING</key>
					<dict/>
					<key>CheckedForUserDefaultShell</key>
					<dict/>
					<key>inputMethod</key>
					<dict/>
					<key>shell</key>
					<dict/>
					<key>source</key>
					<dict/>
				</dict>
				<key>AMProvides</key>
				<dict>
					<key>Container</key>
					<string>List</string>
					<key>Types</key>
					<array>
						<string>com.apple.cocoa.string</string>
					</array>
				</dict>
				<key>ActionBundlePath</key>
				<string>/System/Library/Automator/Run Shell Script.action</string>
				<key>ActionName</key>
				<string>Run Shell Script</string>
				<key>ActionParameters</key>
				<dict>
					<key>COMMAND_STRING</key>
					<string>__COMMAND__</string>
					<key>CheckedForUserDefaultShell</key>
					<true/>
					<key>inputMethod</key>
					<integer>1</integer>
					<key>shell</key>
					<string>/bin/zsh</string>
					<key>source</key>
					<string></string>
				</dict>
				<key>BundleIdentifier</key>
				<string>com.apple.RunShellScript</string>
				<key>CFBundleVersion</key>
				<string>2.0.3</string>
				<key>CanShowSelectedItemsWhenRun</key>
				<false/>
				<key>CanShowWhenRun</key>
				<true/>
				<key>Category</key>
				<array>
					<string>AMCategoryUtilities</string>
				</array>
				<key>Class Name</key>
				<string>RunShellScriptAction</string>
				<key>InputUUID</key>
				<string>F9647DA8-DDE4-4DBF-AF63-B3EBE075E52D</string>
				<key>Keywords</key>
				<array>
					<string>Shell</string>
					<string>Script</string>
					<string>Command</string>
					<string>Run</string>
					<string>Unix</string>
				</array>
				<key>OutputUUID</key>
				<string>99426BF9-0CF9-44FD-A45C-1F5852FBCE28</string>
				<key>UUID</key>
				<string>13179B4B-4993-4353-B2B0-F5EA76418625</string>
				<key>UnlocalizedApplications</key>
				<array>
					<string>Automator</string>
				</array>
				<key>arguments</key>
				<dict>
					<key>0</key>
					<dict>
						<key>default value</key>
						<integer>0</integer>
						<key>name</key>
						<string>inputMethod</string>
						<key>required</key>
						<string>0</string>
						<key>type</key>
						<string>0</string>
						<key>uuid</key>
						<string>0</string>
					</dict>
					<key>1</key>
					<dict>
						<key>default value</key>
						<false/>
						<key>name</key>
						<string>CheckedForUserDefaultShell</string>
						<key>required</key>
						<string>0</string>
						<key>type</key>
						<string>0</string>
						<key>uuid</key>
						<string>1</string>
					</dict>
					<key>2</key>
					<dict>
						<key>default value</key>
						<string></string>
						<key>name</key>
						<string>source</string>
						<key>required</key>
						<string>0</string>
						<key>type</key>
						<string>0</string>
						<key>uuid</key>
						<string>2</string>
					</dict>
					<key>3</key>
					<dict>
						<key>default value</key>
						<string></string>
						<key>name</key>
						<string>COMMAND_STRING</string>
						<key>required</key>
						<string>0</string>
						<key>type</key>
						<string>0</string>
						<key>uuid</key>
						<string>3</string>
					</dict>
					<key>4</key>
					<dict>
						<key>default value</key>
						<string>/bin/sh</string>
						<key>name</key>
						<string>shell</string>
						<key>required</key>
						<string>0</string>
						<key>type</key>
						<string>0</string>
						<key>uuid</key>
						<string>4</string>
					</dict>
				</dict>
				<key>conversionLabel</key>
				<integer>0</integer>
				<key>isViewVisible</key>
				<integer>1</integer>
				<key>location</key>
				<string>309.000000:305.000000</string>
				<key>nibPath</key>
				<string>/System/Library/Automator/Run Shell Script.action/Contents/Resources/Base.lproj/main.nib</string>
			</dict>
			<key>isViewVisible</key>
			<integer>1</integer>
		</dict>
	</array>
	<key>connectors</key>
	<dict/>
	<key>workflowMetaData</key>
	<dict>
		<key>applicationBundleID</key>
		<string>com.apple.finder</string>
		<key>applicationBundleIDsByPath</key>
		<dict>
			<key>/System/Library/CoreServices/Finder.app</key>
			<string>com.apple.finder</string>
		</dict>
		<key>applicationPath</key>
		<string>/System/Library/CoreServices/Finder.app</string>
		<key>applicationPaths</key>
		<array>
			<string>/System/Library/CoreServices/Finder.app</string>
		</array>
		<key>inputTypeIdentifier</key>
		<string>com.apple.Automator.fileSystemObject</string>
		<key>outputTypeIdentifier</key>
		<string>com.apple.Automator.nothing</string>
		<key>presentationMode</key>
		<integer>15</integer>
		<key>processesInput</key>
		<false/>
		<key>serviceApplicationBundleID</key>
		<string>com.apple.finder</string>
		<key>serviceApplicationPath</key>
		<string>/System/Library/CoreServices/Finder.app</string>
		<key>serviceInputTypeIdentifier</key>
		<string>com.apple.Automator.fileSystemObject</string>
		<key>serviceOutputTypeIdentifier</key>
		<string>com.apple.Automator.nothing</string>
		<key>serviceProcessesInput</key>
		<false/>
		<key>systemImageName</key>
		<string>NSActionTemplate</string>
		<key>useAutomaticInputType</key>
		<false/>
		<key>workflowTypeIdentifier</key>
		<string>com.apple.Automator.servicesMenu</string>
	</dict>
</dict>
</plist>
"""#
}
