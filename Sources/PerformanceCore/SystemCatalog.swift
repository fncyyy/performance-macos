/// Plain names for parts of macOS that otherwise look mysterious.
///
/// Only add an entry when you're sure what the process does. An unexplained name is
/// better than a wrong explanation.
public enum SystemCatalog {
    public struct Entry: Sendable, Equatable {
        public var name: String
        public var summary: String
    }

    public static func entry(for process: String) -> Entry? {
        guard let (name, summary) = entries[process] else { return nil }
        return Entry(name: name, summary: summary)
    }

    static let entries: [String: (String, String)] = [
        // Screen and desktop
        "WindowServer": ("Screen drawing", "Draws every window. Rises with many windows, displays or animations"),
        "Dock": ("Dock", "The Dock, Mission Control and the desktop picture"),
        "Finder": ("Finder", "Files, folders and the desktop"),
        "WindowManager": ("Stage Manager", "Arranges windows and Stage Manager"),
        "ControlCenter": ("Control Center", "Control Center and menu bar items"),
        "NotificationCenter": ("Notification Center", "Notifications and widgets"),
        "SystemUIServer": ("Menu bar", "Part of the macOS menu bar"),
        "loginwindow": ("Login window", "Manages your login session"),
        "WallpaperAerialsExtension": ("Moving wallpaper", "Plays the video wallpaper"),
        "WallpaperAgent": ("Wallpaper", "Shows your desktop picture"),
        "MTLCompilerService": ("Graphics setup", "Prepares graphics code for apps"),
        "ScreenSaverEngine": ("Screen saver", "Shows the screen saver"),
        "corebrightnessd": ("Brightness", "Automatic brightness, True Tone and Night Shift"),
        "chronod": ("Widgets", "Keeps widgets up to date"),
        "screencaptureui": ("Screenshot", "Takes screenshots and screen recordings"),

        // Search
        "mds": ("Spotlight", "Decides what Spotlight should index"),
        "mds_stores": ("Spotlight index", "Indexes your files for search. Usually temporary"),
        "mdworker": ("Spotlight reader", "Reads files so they can be searched"),
        "mdworker_shared": ("Spotlight reader", "Reads files so they can be searched"),
        "corespotlightd": ("Spotlight for apps", "Indexes content from inside your apps"),
        "spotlightknowledged": ("Spotlight suggestions", "Prepares smarter search results"),
        "Spotlight": ("Spotlight search", "The Spotlight search window"),

        // iCloud and files
        "bird": ("iCloud Drive", "Syncs iCloud Drive files"),
        "cloudd": ("iCloud sync", "Syncs app data with iCloud"),
        "fileproviderd": ("Cloud files", "Syncs iCloud Drive, Dropbox and other cloud folders"),
        "com.apple.CloudDocs.iCloudDriveFileProvider": ("iCloud Drive", "Syncs iCloud Drive files"),
        "backupd": ("Time Machine", "Backs up your Mac"),
        "backupd-helper": ("Time Machine scheduler", "Starts Time Machine backups"),
        "fseventsd": ("File change log", "Tells apps when files change. Rises when many files are written"),
        "revisiond": ("File versions", "Saves earlier versions of documents"),

        // Photos, media and on-device intelligence
        "photoanalysisd": ("Photos analysis", "Finds people and scenes in your photos, usually while you're away"),
        "photolibraryd": ("Photos library", "Manages your photo library"),
        "mediaanalysisd": ("Photo and video analysis", "Finds text and objects in your photos and videos"),
        "ANECompilerService": ("Neural Engine setup", "Prepares machine learning models to run on this Mac"),
        "VTDecoderXPCService": ("Video playback", "Decodes video for apps"),
        "VTEncoderXPCService": ("Video encoding", "Compresses video for calls, recording and export"),
        "coreaudiod": ("Sound", "Handles all audio"),
        "cameracaptured": ("Camera", "Runs the camera"),
        "suggestd": ("Siri suggestions", "Finds contacts and events in your messages"),
        "duetexpertd": ("App suggestions", "Predicts which apps and actions you'll want"),
        "siriactionsd": ("Shortcuts", "Runs shortcuts and automations"),
        "assistantd": ("Siri", "Handles Siri requests"),

        // Network and devices
        "bluetoothd": ("Bluetooth", "Connects Bluetooth devices"),
        "airportd": ("Wi-Fi", "Manages Wi-Fi connections"),
        "mDNSResponder": ("Network lookup", "Turns website names into addresses"),
        "nsurlsessiond": ("Background downloads", "Downloads and uploads for apps in the background"),
        "configd": ("Network settings", "Keeps track of network configuration"),
        "symptomsd": ("Network health", "Watches the quality of your connections"),
        "sharingd": ("AirDrop and Handoff", "Shares things between your devices"),
        "rapportd": ("Nearby devices", "Connects with your other Apple devices"),
        "locationd": ("Location", "Works out where your Mac is"),
        "searchpartyd": ("Find My", "Helps locate your devices"),

        // Security
        "XProtect": ("XProtect", "Apple's built-in malware scanner"),
        "XprotectService": ("XProtect", "Apple's built-in malware scanner"),
        "syspolicyd": ("App security check", "Checks that apps are safe before they open"),
        "trustd": ("Certificate check", "Checks that secure connections can be trusted"),
        "tccd": ("Privacy permissions", "Controls which apps can use your camera, files and more"),
        "securityd": ("Keychain", "Protects passwords and keys"),
        "secd": ("iCloud Keychain", "Stores and syncs your passwords"),
        "opendirectoryd": ("User accounts", "Looks up users and passwords"),

        // Updates and upkeep
        "softwareupdated": ("Software Update", "Checks for and downloads macOS updates"),
        "mobileassetd": ("System downloads", "Downloads voices, fonts and other macOS extras"),
        "appstoreagent": ("App Store updates", "Downloads and updates App Store apps"),
        "system_installd": ("Installer", "Installs macOS components"),
        "installd": ("Installer", "Installs software packages"),
        "spindump": ("Hang report", "Records why an app stopped responding"),
        "ReportCrash": ("Crash report", "Records why an app crashed"),
        "analyticsd": ("Usage reports", "Collects diagnostics for Apple, if you allow it"),
        "logd": ("System log", "Records messages from macOS and apps"),
        "PerfPowerServices": ("Battery statistics", "Records the battery use shown in System Settings"),
        "powerd": ("Power", "Manages sleep and battery"),
        "thermalmonitord": ("Heat control", "Keeps your Mac from overheating"),
        "dasd": ("Background scheduler", "Picks a good time for background work"),
        "runningboardd": ("App lifecycle", "Tracks which apps are active"),
        "launchd": ("Startup manager", "Starts and supervises everything else"),
        "cfprefsd": ("App settings", "Saves and loads settings for apps"),
        "distnoted": ("App messages", "Passes notices between apps"),
        "sysmond": ("Activity Monitor data", "Supplies figures to Activity Monitor and similar tools"),
    ]
}
