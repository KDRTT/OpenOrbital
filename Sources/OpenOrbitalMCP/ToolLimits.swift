import Foundation

extension RateLimiter {
    /// The helper's limits (docs/history/DESIGN-mcp.md, 3.0): 10 calls per second and 300 per minute for all tools;
    /// validate_recipe 2 per second (3.7). The app has its own limits per operation (`BridgeServer`).
    static var tools: RateLimiter {
        RateLimiter(every: [Window(seconds: 1, calls: 10), Window(seconds: 60, calls: 300)],
                    each: ["validate_recipe": [Window(seconds: 1, calls: 2)]])
    }
}
