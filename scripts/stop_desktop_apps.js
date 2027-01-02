// Ask only running bundles to terminate. A successful request isn't an exit.
ObjC.import("AppKit");

function run(names) {
    const workspace = $.NSWorkspace.sharedWorkspace;
    function managed() {
        return workspace.runningApplications.js.filter(app => {
            const url = app.bundleURL;
            if (!url || url.isNil()) return false;
            const name = ObjC.unwrap(url.lastPathComponent);
            return names.some(candidate => name === candidate + ".app") ||
                ObjC.unwrap(app.bundleIdentifier) === "com.googlecode.iterm2";
        });
    }
    for (const app of managed()) {
        if (!app.terminate) throw Error("Quit denied");
    }
    for (let i = 0; i < 40; i++) {
        if (!managed().length) return "stopped";
        delay(0.25);
    }
    return "busy";
}
