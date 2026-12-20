import OpenOrbitalMCP

// openorbital-mcp: Open Orbital's MCP helper (docs/history/DESIGN-mcp.md). AI clients start it as a child process and speak MCP
// over standard input and output. It takes no arguments, and a release build reads no environment variable (a debug build reads two for its tests): it finds its bundle
// from the kernel's executable path, never from Foundation's main bundle (MCPReviewFixTests sets the variable that would
// move that and checks nothing changes). It reads only the guides, schemas, examples and icon names bundled with the app,
// each a regular file opened without following links; it writes no file, opens no network connection, starts no
// process and reads no device. What needs the app is asked over a Unix socket in the user's folder, of the signed app only.
StdioLoop.runHelper()
