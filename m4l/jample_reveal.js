// Shows a file in Finder with it selected. Used by JampleLive's Keep button.
//
// Runs in Max's built-in Node (node.script), so no third-party external is needed.
// The API's keep reply carries "reveal": "<Mac path>"; the device sends `show_in_finder <path>` here (not `reveal`: node.script
// rejected that name with "extra arguments for message reveal").
const fs = require("fs");
const Max = require("max-api");
const { execFile } = require("child_process");

// Finder's own "reveal" selects the file in a window; `open -R` alone was found to bring
// Finder forward without selecting the slice. The path is passed as an argument (argv), so
// spaces and quotes need no escaping.
const REVEAL = [
  "-e", "on run argv",
  // (not named "target": inside a Finder tell block that means the front window's folder)
  "-e", "set sliceFile to (POSIX file (item 1 of argv)) as alias",
  "-e", "tell application \"Finder\"",
  "-e", "reveal sliceFile",
  "-e", "activate",
  "-e", "end tell",
  "-e", "end run",
];

Max.addHandler("show_in_finder", (...parts) => {
  // A path with spaces arrives as one symbol, but join in case Max split it.
  const path = parts.join(" ").replace(/\\(.)/g, "$1");
  Max.post(`show_in_finder ${path}`);
  if (!fs.existsSync(path)) {
    Max.post(`reveal: no file at ${path}`, Max.POST_LEVELS.ERROR);
    return;
  }
  execFile("osascript", [...REVEAL, path], (error, _stdout, stderr) => {
    if (!error) return;
    Max.post(`reveal failed (${stderr.trim() || error.message}); trying open -R`, Max.POST_LEVELS.ERROR);
    execFile("open", ["-R", path]);
  });
});
