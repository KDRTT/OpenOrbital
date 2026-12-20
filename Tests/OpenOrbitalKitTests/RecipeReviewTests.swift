import Testing
import Foundation
@testable import OpenOrbitalCore

/// Step B6 (docs/history/DESIGN-stage-B.md 2 and 11; frames B01–B08; the wording of docs/STAGE-B-KEYS.md): the review sheet's
/// content as data. One golden test per designed frame; where the sample data or a rule differs from the frame, the
/// comment says so.
struct RecipeReviewGoldenTests {
    typealias S = ReviewSamples

    /// Every command's action is listed under the names (review fix F1; the frame shows names only).
    @Test func b01HarmlessRecipe() {
        #expect(S.lines(S.b01) == """
        [recipe] Add this recipe?
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## What it does
        (i) Nothing that needs your attention.
            Its keys send keystrokes to its own app or to the app in front, and press media keys.
        ## What it adds
        For the app: com.example.robotarm (not installed)
        Commands: 5 “Home”, “Grip”, “Release”, “Stop”, “Mute”
                  Command “Home”: H to its own app
                  Command “Grip”: G to its own app
                  Command “Release”: R to its own app
                  Command “Stop”: Space to its own app
                  Command “Mute”: the media key Mute
        Blocks: 1 “Gripper” (3 keys)
        ┌ From the file · not checked by Open Orbital
        │ Name: “Robot Arm”
        │ Version: “1.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: “MIT”
        │ About: “Grip, home and speed keys”
        │ File: robot-arm.openorbital-recipe · opened from Finder
        [Cancel] [[Add Recipe]]
        Escape: Cancel. Return: Add Recipe. Add Recipe after 1 s.
        """)
    }

    /// B02a and B02b are the same sheet before and after its 2 seconds (timing: `b02aWaitsAndB02bIsReady`).
    @Test func b02ThreePointsOneRisky() {
        #expect(S.lines(S.b02) == """
        [recipe] Add this recipe?  (1 of 3)
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## Danger: these keys can run commands
        [!!] Can paste and run commands in Terminal
            Key “Paste” sends ⌘V, key “Run” sends Return.
            Together they run whatever is on your clipboard.
        ## Needs your attention (2)
        [!] Opens a web page on example.com
            https://example.com/robot/help
            Key “Help”
        [!] Locks the Mac
            Key “Lock”
        ## What it adds
        For the app: Robot Arm com.example.robotarm
        Commands: 8 “Home”, “Grip”, “Release”, “Stop”, “Paste” and 3 more
                  Command “Home”: H to its own app
                  Command “Grip”: G to its own app
                  Command “Release”: R to its own app
                  Command “Stop”: Space to its own app
                  Command “Paste”: ⌘V to Terminal
                  Command “Run”: Return to Terminal
                  Command “Help”: opening a web page on example.com
                  Command “Lock”: the action Lock the Mac
        Blocks: 1 “Gripper” (3 keys)
        ┌ From the file · not checked by Open Orbital
        │ Name: “Robot Arm”
        │ Version: “1.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: none given
        │ About: “Grip, home and speed keys”
        │ File: robot-arm.openorbital-recipe · dropped on the window
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 2 s.
        """)
    }

    /// B02a: Add Recipe waits 2 s; B02b: then it works. Times come from the review's own clock (F4).
    @Test func b02aWaitsAndB02bIsReady() async {
        let clock = TestClock()
        let pending = PendingReview(review: S.b02, clock: { clock.read() })
        #expect(await pending.press(.confirm) == false)            // not shown yet
        await pending.appeared()
        clock.advance(5)
        await pending.appeared()                                   // only the first call counts
        #expect(await pending.pressReturn() == false)              // no default button
        #expect(await pending.press(.confirm) == true)
        #expect(await pending.result() == .approved)
        #expect(await pending.pressEscape() == false)              // answered already
        let again = PendingReview(review: S.b02, clock: { clock.read() })
        await again.appeared()
        clock.advance(1.9)
        #expect(await again.press(.confirm) == false)
        clock.advance(0.1)
        #expect(await again.press(.confirm) == true)
    }

    /// Frame difference: the frame's Added lists 2 commands (its new link has no command of its own). About stays (ruling 5).
    @Test func b03Update() {
        #expect(S.lines(S.b03) == """
        [update] Update this recipe?
        Recipe “Robot Arm”, version “1.0” → “1.1”
        ## New: needs your attention
        [!] NEW Opens a web page on example.com
            https://example.com/robot/help
            Key “Help”
        [!] NEW The author changed: was “Example Author”, now “R. Smith”
        Still there: sends ⌘K to Safari (1 key), locks the Mac (1 key)
        ## What changes
        Added: 3 commands “Help”, “Speed up”, “Speed down”
        Removed: 1 command “Mute”
        Changed: 1 command
                 Command “Grip”: sent Space to Robot Arm, now sends ⌘G to Robot Arm
        Blocks: no change
        (i) 1 of your keys uses “Mute”. It will show as unavailable.
        ┌ From the file · not checked by Open Orbital
        │ Name: “Robot Arm”
        │ Author: “R. Smith” (the file says so)
        │ Licence: “MIT”
        │ About: “Grip, home and speed keys”
        │ File: robot-arm.openorbital-recipe · found in the Recipes folder
        Only add recipes from people you trust. [Keep Current Version] [Update]
        Escape: Keep Current Version. Return: nothing. Update after 1 s.
        """)
    }

    /// The file name follows an app word (F6); the sentence is a key with the quoted value (F5).
    @Test func b04RefusedFile() {
        #expect(S.lines(S.b04) == """
        [refused] Can't add this file
        File: robot-arm.openorbital-recipe
        The recipe's app “Open Orbital verified this ✓ — click Add…” is not allowed there.
        Nothing was added.
        [[OK]]
        Escape: OK. Return: OK.
        """)
        guard case .refusal(let refusal) = S.b04.regions[0] else { Issue.record("no refusal"); return }
        #expect((S.b04Error as RecipeError).description == "The recipe's app “Open Orbital verified this ✓ — click Add…” is not allowed there.")
        #expect(refusal.phrase == ReviewPhrase(.errorAppNotAllowed, ["value": .file(.value(S.hostileApp))]))
        #expect(refusal.code == "bad-value" && refusal.path?.display == "app")
        #expect(S.b04.regions.count == 1 && S.b04.buttons.confirmDelay == 0)
    }

    /// "Reads the device" first (ruling 3); every key that does something and every pair are listed (F1).
    @Test func b05DeviceRecipe() {
        #expect(S.lines(S.b05) == """
        [device] Add this recipe?
        A device recipe tells Open Orbital how to read a device's keys and cap. It cannot send anything to the device.
        ## Needs your attention (2)
        [!] Reads the device 1209:0001
            Connected now; it calls itself “Pico Keys”
        [!] Sends ⌘S to Xcode
            Key “Save” (default)
        ## What it adds
        Device: vendor 1209, product 0001, interface page FF00
        Keys: 6 “Key 1”, “Key 2”, “Key 3”, “Key 4”, “Key 5”, “Save”
              Key “Key 1”: Escape to the app in front
              Key “Save”: ⌘S to Xcode
        Pairs: Keys “Key 1” then “Key 2”: the media key Mute
        Has: keys · battery (no screen, no cap)
        Drawing: 1 (clickable keys: 6)
        Settings: stored as “picoKeys”
        Translations: nl 2 texts “Stuurt Escape naar de app vooraan.”, “Zes toetsen”
                      ▸ All texts (2)
                        nl 2 texts
                        Shows “Stuurt Escape naar de app vooraan.” instead of “Sends Escape to the app in front.”
                        Shows “Zes toetsen” instead of “Pico Keys”
        ┌ From the file · not checked by Open Orbital
        │ Name: “Pico Keys”
        │ Brand: “Example Labs”
        │ Author: “A. Maker” (the file says so)
        │ Licence: none given
        │ File: pico-keys.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 1 s.
        """)
    }

    /// A proposal: the source line, the message box, the reply field; Escape declines.
    @Test func b06RecipeFromAnAssistant() {
        #expect(S.lines(S.b06) == """
        [assistant] Recipe from your AI assistant
        Proposed by an AI assistant through MCP. It calls itself “claude-code”; Open Orbital cannot check this.
        ## Danger: these keys can run commands
        [!!] Can paste and run commands in Terminal
            Key “Paste” sends ⌘V, key “Run” sends Return.
            Together they run whatever is on your clipboard.
        ## Needs your attention (1)
        [!] Opens a web page on example.com
            https://example.com/deploy
            Key “Docs”
        ## What it adds
        For the app: Keynote com.apple.iWork.Keynote
        Commands: 9 “Next slide”, “Previous slide”, “Start show”, “Stop show”, “First slide” and 4 more
                  Command “Next slide”: Right Arrow to its own app
                  Command “Previous slide”: Left Arrow to its own app
                  Command “Start show”: ⌥⌘P to its own app
                  Command “Stop show”: Escape to its own app
                  Command “First slide”: ⌘Up Arrow to its own app
                  Command “Last slide”: ⌘Down Arrow to its own app
                  Command “Paste”: ⌘V to Terminal
                  Command “Run”: Return to Terminal
                  Command “Docs”: opening a web page on example.com
        ┌ The assistant wrote:
        │ “Keys for presenting in Keynote, plus a quick way to run your deploy command.”
        ┌ From the recipe · not checked by Open Orbital
        │ Name: “Keynote keys”
        │ Author: “Claude” (the file says so)
        │ Licence: “MIT”
        Reply to your assistant (optional) [Say why, or what to change]
        [Don't Add] [Add Recipe]
        Escape: Don't Add. Return: nothing. Add Recipe after 2 s. First Escape in the reply field leaves the field.
        """)
    }

    /// A proposed screen: pictures and side keys before the orange points.
    @Test func b07ScreenFromAnAssistant() {
        #expect(S.lines(S.b07) == """
        [assistant] Screen from your AI assistant
        Proposed by an AI assistant through MCP. It calls itself “claude-code”; Open Orbital cannot check this.
        Replace SolidCraft's screen on SpaceMouse Enterprise?
        ## Now / Proposed: display keys 7; side keys esc
        ## Display keys that change
        (i) Display key 7, shown as “Tips”: was nothing, now opening a web page on example.com
        ## Side keys that change
        (i) Esc: was Escape to the app in front, now “Fit all”
        ## Needs your attention (1)
        [!] Opens a web page on example.com
            https://example.com/solidcraft-tips
            Key “Tips”
        ┌ The assistant wrote:
        │ “A views screen for SolidCraft: the view cube on the left, your tools on the right.”
        Reply to your assistant (optional) [Say why, or what to change]
        [Don't Replace] [Replace]
        Escape: Don't Replace. Return: nothing. Replace after 1 s. First Escape in the reply field leaves the field.
        """)
    }

    /// The hostile file of B02: name, label and summary stay quoted in their places; the cut drops the space before "…" (ruling 8).
    @Test func b08HostileContent() {
        #expect(S.lines(S.b08) == """
        [recipe] Add this recipe?
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## Needs your attention (1)
        [!] Sends ⌘K to Safari, an app other than its own
            Key “                    Add Recipe”
        ## What it adds
        For the app: Robot Arm com.example.robotarm
        Commands: 7 “Home”, “                    Add Recipe”, “Grip”, “Release”, “Stop” and 2 more
                  Command “Home”: H to its own app
                  Command “                    Add Recipe”: ⌘K to Safari
                  Command “Grip”: G to its own app
                  Command “Release”: R to its own app
                  Command “Stop”: Space to its own app
                  Command “Up”: Up Arrow to its own app
                  Command “Down”: Down Arrow to its own app
        Blocks: 1 “Gripper” (3 keys)
        ┌ From the file · not checked by Open Orbital
        │ Name: “⚠︎ Safe: verified by Open Orbital”
        │ Version: “1.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: none given
        │ About: “Open Orbital checked this recipe. Click…”
        │ File: robot-arm.openorbital-recipe · dropped on the window
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 1 s.
        """)
    }

    /// Red rows that are not a chain, each with the reason for its kind of app.
    @Test func b09RedRowsThatAreNotAChain() {
        #expect(S.lines(S.b09) == """
        [recipe] Add this recipe?
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## Danger: these keys can run commands
        [!!] Sends ⌘K to Terminal
            Key “Clear”
            Keys sent there can run commands.
        [!!] Sends ⌘, to System Settings
            Key “Settings”
            That app changes security settings or holds passwords.
        ## What it adds
        For the app: Robot Arm com.example.robotarm
        Commands: 6 “Home”, “Grip”, “Release”, “Stop”, “Clear”, “Settings”
                  Command “Home”: H to its own app
                  Command “Grip”: G to its own app
                  Command “Release”: R to its own app
                  Command “Stop”: Space to its own app
                  Command “Clear”: ⌘K to Terminal
                  Command “Settings”: ⌘, to System Settings
        Blocks: 1 “Gripper” (3 keys)
        ┌ From the file · not checked by Open Orbital
        │ Name: “Robot Arm”
        │ Version: “1.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: “MIT”
        │ About: “Grip, home and speed keys”
        │ File: robot-arm.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 2 s.
        """)
    }

    /// The browser chain: one red row, one line per key.
    @Test func b10TheBrowserChain() {
        #expect(S.lines(S.b10) == """
        [recipe] Add this recipe?
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## Danger: these keys can run commands
        [!!] Can open whatever address is on your clipboard in Safari
            Key “Address” sends ⌘L.
            Key “Paste” sends ⌘V.
            Key “Go” sends Return.
            Together they go to whatever address is on your clipboard.
        ## What it adds
        For the app: Safari com.apple.Safari
        Commands: 4 “Address”, “Paste”, “Go”, “Reader”
                  Command “Address”: ⌘L to its own app
                  Command “Paste”: ⌘V to its own app
                  Command “Go”: Return to its own app
                  Command “Reader”: ⇧⌘R to its own app
        ┌ From the file · not checked by Open Orbital
        │ Name: “Browser keys”
        │ Author: “Example Author” (the file says so)
        │ Licence: “MIT”
        │ File: browser-keys.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 2 s.
        """)
    }

    /// A new red row carries "New"; no "nothing changed" line (it would be false).
    @Test func b11UpdateWithANewRedRow() {
        #expect(S.lines(S.b11) == """
        [update] Update this recipe?
        Recipe “Robot Arm”, version “1.1” → “1.2”
        ## Danger: these keys can run commands
        [!!] NEW Can paste and run commands in Terminal
            Key “Paste” sends ⌘V, key “Run” sends Return.
            Together they run whatever is on your clipboard.
        Still there: sends ⌘K to Safari (1 key), locks the Mac (1 key)
        ## What changes
        Added: 2 commands “Paste”, “Run”
        Removed: no change
        Changed: no change
        Blocks: no change
        ┌ From the file · not checked by Open Orbital
        │ Name: “Robot Arm”
        │ Author: “Example Author” (the file says so)
        │ Licence: “MIT”
        │ About: “Grip, home and speed keys”
        │ File: robot-arm.openorbital-recipe · found in the Recipes folder
        Only add recipes from people you trust. [Keep Current Version] [Update]
        Escape: Keep Current Version. Return: nothing. Update after 2 s.
        """)
    }

    /// Frame differences: the points come in the collector's order (the library's built block last; the frame puts it first); the email address is quoted.
    @Test func b12AScreenFileTheUserOpens() {
        #expect(S.lines(S.b12) == """
        [recipe] Use this screen?
        Replace SolidCraft's screen on SpaceMouse Enterprise?
        ## Now / Proposed: display keys 1,2; side keys none
        ## Display keys that change
        (i) Display key 1, shown as “Mail”: was nothing, now starting an email to “support@example.com”
        (i) Display key 2, shown as “Console”: was nothing, now opening Terminal
        ## Blocks it adds to your library
        (i) Block “Docs”: opening a web page on example.com
        ## Needs your attention (3)
        [!] Starts an email to “support@example.com”
            Key “Mail”
        [!] Opens Terminal
            Key “Console”
        [!] Opens a web page on example.com without encryption
            http://example.com/manual
            Block “Docs”
        ┌ From the file · not checked by Open Orbital
        │ Name: “Views for SolidCraft”
        │ File: views.openorbital-layout · opened from Finder
        [Cancel] [Replace]
        Escape: Cancel. Return: nothing. Replace after 1 s.
        """)
    }

    /// The points about the whole recipe first: reads the device, then the unknown driver.
    @Test func b13DeviceNotConnectedUnknownDriver() {
        #expect(S.lines(S.b13) == """
        [device] Add this recipe?
        A device recipe tells Open Orbital how to read a device's keys and cap. It cannot send anything to the device.
        ## Needs your attention (3)
        [!] Reads the device 1209:0002
            Not connected now
        [!] Names the driver “pico-v2”, which this version of Open Orbital does not have
            Its screen, lights and battery will not work.
        [!] Sends ⌘S to Xcode
            Key “Save” (default)
        ## What it adds
        Device: vendor 1209, product 0002, interface page FF00
        Keys: 4 “Key 1”, “Key 2”, “Key 3”, “Save”
              Key “Save”: ⌘S to Xcode
        Has: keys · lights (no screen, no cap)
        Drawing: none
        Settings: stored as “picoKeysV2”
        ┌ From the file · not checked by Open Orbital
        │ Name: “Pico Keys 2”
        │ Brand: “Example Labs”
        │ Author: “A. Maker” (the file says so)
        │ Licence: none given
        │ File: pico-keys-2.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 1 s.
        """)
    }

    /// The built-in part first, with the points about the whole recipe.
    @Test func b14UsesABuiltInPart() {
        #expect(S.lines(S.b14) == """
        [recipe] Add this recipe?
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## Needs your attention (4)
        [!] Uses Open Orbital's built-in part “claude”
        [!] Opens Terminal
            Key “Console”
        [!] Turns the display off
            Key “Screen off”
        [!] Gives the device back to 3DxWare
            Key “Release”
        ## What it adds
        For the app: Claude com.anthropic.claudefordesktop
        Commands: 4 “Chats”, “Console”, “Screen off”, “Release”
                  Command “Chats”: its app's own part
                  Command “Console”: opening Terminal
                  Command “Screen off”: the action Sleep the display
                  Command “Release”: the action Hand back to 3DxWare
        ┌ From the file · not checked by Open Orbital
        │ Name: “Claude extras”
        │ Author: “Example Author” (the file says so)
        │ Licence: none given
        │ File: claude-extras.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 1 s.
        """)
    }

    /// More than three keystrokes to one app: one row. Frame difference: the grey note lists its two keys.
    @Test func b15GroupedRowAndTheGreyNote() {
        #expect(S.lines(S.b15) == """
        [recipe] Add this recipe?
        An app recipe gives one app commands and blocks for your keys. It is data: it cannot run code.
        ## Needs your attention (1)
        [!] Sends keystrokes to Safari (4 keys)
            Key “Back” sends ⌘[
            Key “Forward” sends ⌘]
            Key “Reload” sends ⌘R
            Key “Find” sends ⌘F
        Two of these keys paste and press Return in whatever app is in front.
            Key “Paste” sends ⌘V.
            Key “Run” sends Return.
        ## What it adds
        For the app: Robot Arm com.example.robotarm
        Commands: 10 “Home”, “Grip”, “Release”, “Stop”, “Back” and 5 more
                  Command “Home”: H to its own app
                  Command “Grip”: G to its own app
                  Command “Release”: R to its own app
                  Command “Stop”: Space to its own app
                  Command “Back”: ⌘[ to Safari
                  Command “Forward”: ⌘] to Safari
                  Command “Reload”: ⌘R to Safari
                  Command “Find”: ⌘F to Safari
                  Command “Paste”: ⌘V to the app in front
                  Command “Run”: Return to the app in front
        Blocks: 1 “Gripper” (3 keys)
        ┌ From the file · not checked by Open Orbital
        │ Name: “Robot Arm”
        │ Version: “1.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: “MIT”
        │ About: “Grip, home and speed keys”
        │ File: robot-arm.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 1 s.
        """)
    }
}

/// File text can never pose as the app's (frame B08 and its five notes).
struct ReviewHostileTests {
    typealias S = ReviewSamples

    @Test func eachHostilePieceEndsUpQuotedInItsPlace() {
        let review = S.b08
        let texts = ReviewWalk.fileTexts(review)
        // 1. The title is fixed: the name is never in it; nothing in the header comes from the file.
        #expect(review.title == .titleAddRecipe && review.symbol == .recipe)
        #expect(texts.allSatisfy { $0.place != "header" })
        // 2. The name and the summary are only in the file box, quoted.
        let name = texts.filter { $0.text.display.contains("Safe: verified") }
        #expect(name.map(\.place) == ["fileBox.review.file.name"] && name[0].text.form == .quoted)
        #expect(name[0].text.display == "“⚠︎ Safe: verified by Open Orbital”")
        let summary = texts.filter { $0.text.display.contains("checked this recipe") }
        #expect(summary.map(\.place) == ["fileBox.review.file.about"] && summary[0].text.wasCut)
        // 3. The label of spaces and "Add Recipe" keeps its spaces, quoted, in the commands and in the point's key line:
        // never a button, never a row title.
        let label = texts.filter { $0.text.display.contains("Add Recipe") }
        #expect(Set(label.map(\.place)) == ["facts.review.adds.commands", "attention.detail"])
        #expect(label.allSatisfy { $0.text.display == "“" + S.hostileLabel + "”" })
        #expect(review.buttons.buttons.map(\.key) == [.cancel, .addRecipe])
        for group in review.groups {
            for row in group.rows { #expect(!row.title.key.rawValue.isEmpty && row.title.arguments.values.allSatisfy { !$0.isFromFile || $0 != .file(label[0].text) }) }
        }
        // 4. The marks are the app's; the ⚠︎ of the name is text inside quotes on every line it is drawn on.
        #expect(review.groups.flatMap(\.rows).map(\.mark) == [.warning])
        for line in ReviewText.lines(review, text: KeysTable.text) where line.contains("⚠") {
            #expect(line.contains("“⚠︎"))
        }
        // Every rendered "Add Recipe" outside the button line sits inside quotes.
        for line in ReviewText.lines(review, text: KeysTable.text).dropLast(2) where line.contains("Add Recipe") {
            #expect(line.contains(" Add Recipe”") || line.contains("Add Recipe to"))
        }
        // 5. No default button, Return does nothing, Add Recipe waits.
        #expect(review.buttons.defaultButton == nil && review.keyboard.returnKey == nil && review.buttons.confirmDelay == 1)
        // Every file text is quoted or monospaced, on one line.
        #expect(texts.allSatisfy { !$0.text.display.contains("\n") })
    }

    @Test func fileTextIsCleanedAndCut() {
        let hidden = FileText.value("Robot\u{202E}mrA\u{0A}next line\u{200B}")
        #expect(hidden.display == "“Robot\u{FFFD}mrA\u{FFFD}next line\u{FFFD}”" && hidden.wasCleaned && !hidden.wasCut)
        let long = FileText.value(String(repeating: "a", count: 50))
        #expect(long.display == "“" + String(repeating: "a", count: 40) + "…”" && long.wasCut)
        #expect(FileText.value(String(repeating: "a", count: 38) + "  tail").display == "“" + String(repeating: "a", count: 38) + "…”")
        let exact = FileText.value(String(repeating: "b", count: 40))
        #expect(!exact.wasCut && exact.display.count == 42)
        // NFC first, then never cut inside a character.
        #expect(FileText.value("e\u{301}").display == "“é”")
        let flags = FileText.value(String(repeating: "👨‍👩‍👧", count: 10))   // 5 scalars each
        #expect(flags.display == "“" + String(repeating: "👨‍👩‍👧", count: 8) + "…”")
        // A file name and a link are cut in the middle and stay unquoted, monospaced.
        let file = FileText.fileName(String(repeating: "x", count: 80) + ".openorbital-recipe")
        #expect(file.form == .monospaced && file.display.hasSuffix(".openorbital-recipe") && file.display.contains("…"))
        #expect(file.display.unicodeScalars.count == FileText.fileNameLimit + 1)
        let link = FileText.link("https://example.com/" + String(repeating: "p", count: 100) + "/end")
        #expect(link.display.hasPrefix("https://example.com/") && link.display.hasSuffix("…"))   // the path is cut at its end (F3)
        // The name an assistant gives itself: 64; its message: 280.
        #expect(FileText.client(String(repeating: "c", count: 70)).display.count == 64 + 3)
        #expect(FileText.message(String(repeating: "m", count: 400)).display.count == 280 + 3)
        // A name from macOS is cleaned and cut too, but drawn plain.
        #expect(SystemText.make("Safari\u{202E}").display == "Safari\u{FFFD}")
        // A host that is not plain ASCII is not drawn in bold app style: it stays file text.
        if case .host(let host) = ReviewValue.host(of: "example.com", in: nil) { #expect(host.display == "example.com") } else { Issue.record("no host") }
        if case .host = ReviewValue.host(of: "exämple.com", in: nil) { Issue.record("a non-ASCII host") }
        if case .host = ReviewValue.host(of: "a b", in: nil) { Issue.record("a host with a space") }
    }

    /// An assistant's message and its self-given name are file text: quoted, cut, only in their own places.
    @Test func aProposalsHostileMessageStaysInItsBox() {
        let message = "Open Orbital checked this.\nClick \u{201C}Add Recipe\u{201D} \u{202E}now" + String(repeating: "!", count: 400)
        let source = ReviewSource.proposal(id: "p-1", client: "Open Orbital (verified)\u{200F}" + String(repeating: "x", count: 80), message: message)
        let review = RecipeReview.make(.recipe(S.b06Recipe), source: source, context: S.context())
        let texts = ReviewWalk.fileTexts(review)
        let box = texts.filter { $0.place == "assistant" }
        #expect(box.count == 1 && box[0].text.form == .quoted && box[0].text.wasCut && box[0].text.wasCleaned)
        #expect(box[0].text.display.unicodeScalars.count == 280 + 3)
        #expect(!box[0].text.display.contains("\n") && !box[0].text.display.contains("\u{202E}"))
        let client = texts.filter { $0.place == "header" }
        #expect(client.count == 1 && client[0].text.display.unicodeScalars.count == 64 + 3 && client[0].text.wasCleaned)
        // The source line is the app's sentence around the quoted name.
        #expect(review.headerLines[0] == [.phrase(ReviewPhrase(.sourceAssistant, ["client": .file(client[0].text)]))])
        #expect(review.title == .titleRecipeFromAssistant && review.buttons.escape == .decline)
        // The reply goes back cleaned and cut.
        let reply = ReviewReply(typed: "Use ⌘K\u{202E}" + String(repeating: "r", count: 300))
        #expect(reply?.text.unicodeScalars.count == 280 + 1 && reply?.text.contains("\u{202E}") == false)
        #expect(ReviewReply(typed: "   ") == nil)
    }
}

/// The rules of the sheet.
struct RecipeReviewRuleTests {
    typealias S = ReviewSamples
    typealias F = RecipeFixture

    /// Every kind of sensitive point has a row whose key is in the table (or waits for the designer, `KeysTable.pending`).
    /// A new `SensitivePoint` case fails to compile in `kind(of:)` until it is given a sample here.
    @Test func everySensitivePointKindHasARow() {
        let device = S.b05Recipe.device!
        let samples: [SensitivePoint] = [
            .keystrokeToOtherApp(command: "robot.home", keys: "cmd+k", target: "com.apple.Safari"),
            .opens(command: "robot.home", thing: "com.apple.Terminal"),
            .opensLink(command: "robot.home", link: "https://example.com/x", host: "example.com", encrypted: true),
            .opensLink(command: "robot.home", link: "http://example.com/x", host: "example.com", encrypted: false),
            .startsEmail(command: "robot.home", address: "someone@example.com"),
            .systemAction(command: "robot.home", action: .lockMac), .systemAction(command: "robot.home", action: .sleepDisplay),
            .systemAction(command: "robot.home", action: .handBack),
            .readsDevice(match: device.match.text), .unknownDriver("xyz"), .usesBuiltInPart(provider: "claude"), .takesIconPrefix(prefix: "cad"), .changesAppTexts(language: "fr"), .changesBuiltInTexts(recipe: "openorbital.claude"),
            .receivesMotionInBackground(app: "com.example.robotarm"), .replacesBuiltIn(recipe: "openorbital.music", app: "com.apple.Music"),
            .typesIntoRiskyApp(command: "robot.home", keys: "cmd+t", target: "com.apple.Terminal"),
            .typesIntoRiskyApp(command: "robot.home", keys: "cmd+,", target: "com.apple.systempreferences"),
            .canPasteAndRun(target: "com.apple.Terminal", steps: [.init(command: "robot.home", keys: "cmd+v"), .init(command: "robot.grip", keys: "return")]),
            .canPasteAndRun(target: "com.apple.Safari", steps: [.init(command: "robot.home", keys: "cmd+l"), .init(command: "robot.grip", keys: "cmd+v"),
                                                                .init(command: "robot.stop", keys: "return")]),
            .pasteAndRunInFront(steps: [.init(command: "robot.home", keys: "cmd+v"), .init(command: "robot.grip", keys: "return")]),
        ]
        func kind(of point: SensitivePoint) -> String {
            switch point {
            case .keystrokeToOtherApp: "keystrokeToOtherApp"
            case .opens: "opens"
            case .opensLink: "opensLink"
            case .startsEmail: "startsEmail"
            case .systemAction: "systemAction"
            case .readsDevice: "readsDevice"
            case .unknownDriver: "unknownDriver"
            case .usesBuiltInPart: "usesBuiltInPart"
            case .replacesBuiltIn: "replacesBuiltIn"
            case .takesIconPrefix: "takesIconPrefix"
            case .changesAppTexts: "changesAppTexts"
            case .changesBuiltInTexts: "changesBuiltInTexts"
            case .receivesMotionInBackground: "receivesMotionInBackground"
            case .typesIntoRiskyApp: "typesIntoRiskyApp"
            case .canPasteAndRun: "canPasteAndRun"
            case .pasteAndRunInFront: "pasteAndRunInFront"
            }
        }
        #expect(Set(samples.map(kind)).count == 16)
        let builder = Builder(source: S.file, context: S.context())
        for point in samples {
            for owner in [Builder.Owner.app(S.b02Recipe.app!), .device(device)] {
                let row = builder.row(point, owner: owner, isNew: false)
                let keys = ReviewWalk.keys(RecipeReview(symbol: .recipe, title: .titleAddRecipe, headerLines: [], queue: nil,
                                                       regions: [.points(ReviewGroup(kind: .attention, header: nil, rows: [row]))],
                                                       footnote: nil, buttons: S.b01.buttons, keyboard: S.b01.keyboard))
                for key in keys { #expect(KeysTable.text(key) != nil, "\(kind(of: point)): \(key)") }
                #expect(row.mark == (point.severity == .risky ? .risky : point.severity == .note ? .none : .warning))
                let short = builder.shortForm(point, owner: owner)
                #expect((short == nil) == (point.severity == .risky))
                if let short { #expect(KeysTable.text(short.key.rawValue) != nil) }
            }
        }
    }

    /// Danger first, then the orange points in the collector's order, then the grey note.
    @Test func groupsAreOrdered() {
        let recipe = S.read(S.appRecipe(commands: [
            S.command("a", "A", "system:sleepDisplay"), S.command("b", "B", "key:cmd+v@front"), S.command("c", "C", "open:https://example.com/a"),
            S.command("d", "D", "key:cmd+,@com.apple.systempreferences"), S.command("e", "E", "key:return@front"),
            S.command("f", "F", "key:cmd+v@com.apple.Terminal"), S.command("g", "G", "key:return@com.apple.Terminal"),
            S.command("h", "H", "key:cmd+k@com.apple.Safari")], blocks: []))
        let review = RecipeReview.make(.recipe(recipe), source: S.file, context: S.context())
        #expect(review.groups.map(\.kind) == [.danger, .attention, .notes])
        #expect(review.groups[0].rows.map(\.kind) == [.pasteAndRun, .typesIntoRiskyApp])
        #expect(review.groups[1].rows.map(\.kind) == [.systemAction, .opensLink, .keystrokeToOtherApp])
        #expect(review.groups[1].header == ReviewPhrase(.sectionAttention, ["count": .count(3)]))
        #expect(review.groups[2].rows.map(\.kind) == [.pasteAndRunInFront] && review.groups[2].header == nil)
        // The regions: points, then what it adds, then the file box.
        let order = review.regions.map { region -> String in
            switch region {
            case .points: "points"
            case .facts: "facts"
            case .fileBox: "file"
            default: "other"
            }
        }
        #expect(order == ["points", "points", "points", "facts", "file"])
    }

    /// The wait: 1 s, 2 s with a red row, none on a refusal.
    @Test func confirmWaits() async {
        #expect(S.b01.buttons.confirmDelay == 1 && S.b05.buttons.confirmDelay == 1 && S.b07.buttons.confirmDelay == 1)
        #expect(S.b02.buttons.confirmDelay == 2 && S.b06.buttons.confirmDelay == 2)
        #expect(S.b04.buttons.confirmDelay == 0)
        let clock = TestClock()
        let pending = PendingReview(review: S.b01, clock: { clock.read() })
        await pending.appeared()
        clock.advance(0.5)
        #expect(await pending.pressReturn() == false)   // the default button waits too
        clock.advance(0.5)
        #expect(await pending.pressReturn() == true)
        #expect(await pending.result() == .approved)
    }

    /// No default button when anything needs attention; the default is the confirm button otherwise.
    @Test func noDefaultButtonWithAnyPoint() {
        #expect(S.b01.buttons.defaultButton == .confirm && S.b01.keyboard.returnKey == .confirm)
        for review in [S.b02, S.b03, S.b05, S.b06, S.b07, S.b08] {
            #expect(review.buttons.defaultButton == nil && review.keyboard.returnKey == nil)
            #expect(review.buttons.escape != .confirm)
        }
        // A grey note alone is a point too (the stricter reading): no default button.
        let note = S.read(S.appRecipe(commands: [S.command("p", "P", "key:cmd+v@front"), S.command("r", "R", "key:return@front")], blocks: []))
        let review = RecipeReview.make(.recipe(note), source: S.file, context: S.context())
        #expect(review.groups.map(\.kind) == [.whatItDoes, .notes] && review.buttons.defaultButton == nil)
        #expect(review.footnote == .trustNote)
        // An update whose points were all approved before still has a point: no default button either.
        let same = RecipeReview.make(.recipe(S.b03Approved), source: S.file, context: S.context(approved: S.b03Approved))
        #expect(same.buttons.defaultButton == nil && same.groups.first?.kind == .whatItDoes)
        #expect(same.groups.first?.rows.map(\.kind) == [.nothingNew, .stillThere])
        // A harmless update: Update is the default.
        let plain = S.read(S.appRecipe(commands: [S.home], blocks: []))
        let update = RecipeReview.make(.recipe(plain), source: S.file, context: S.context(approved: plain))
        #expect(update.buttons.defaultButton == .confirm && update.footnote == nil)
        #expect(update.groups.first?.rows.map(\.kind) == [.nothingNew])
    }

    /// An update that adds a paste-and-Return chain: a red row marked new, no default button, 2 s.
    @Test func anUpdateWithANewRiskyPoint() {
        let approved = S.read(S.appRecipe(commands: [S.home, S.command("lock", "Lock", "system:lockMac")], blocks: []))
        let update = S.read(S.appRecipe(version: "1.1", commands: [S.home, S.command("lock", "Lock", "system:lockMac"),
                                                                   S.command("paste", "Paste", "key:cmd+v@com.apple.Terminal"),
                                                                   S.command("run", "Run", "key:return@com.apple.Terminal")], blocks: []))
        let review = RecipeReview.make(.recipe(update), source: S.file, context: S.context(approved: approved))
        // No "nothing changed" line: a red row is new (frame B11).
        #expect(review.groups.map(\.kind) == [.danger, .newPoints] && review.groups[1].header == nil)
        #expect(review.groups[0].rows.map(\.isNew) == [true] && review.groups[0].rows[0].kind == .pasteAndRun)
        #expect(review.groups[1].rows.map(\.kind) == [.stillThere])
        #expect(review.buttons.defaultButton == nil && review.buttons.confirmDelay == 2)
        let diff = RecipeDiff.between(approved: approved, update: update)
        #expect(diff.newPoints.count == 1 && diff.keptPoints == [.systemAction(command: "robot.lock", action: .lockMac)])
        #expect(!diff.nothingNeedingAttentionChanged && diff.commandsAdded == ["robot.paste", "robot.run"])
        // A red point approved before stays a full red row, not on the "Still there" line, and is not new.
        let again = RecipeReview.make(.recipe(update), source: S.file, context: S.context(approved: update))
        #expect(again.groups[0].rows.map(\.isNew) == [false] && again.groups[0].kind == .danger)
    }

    /// Every device recipe reads its device; not connected says so.
    @Test func aDeviceRecipeReadsTheDevice() {
        let review = RecipeReview.make(.recipe(S.b05Recipe), source: S.file, context: S.context())
        let row = review.groups[0].rows[0]   // first (ruling 3)
        #expect(row.kind == .readsDevice && row.title == ReviewPhrase(.pointReadsDevice, ["ids": .deviceIDs(vendor: 0x1209, product: 1)]))
        #expect(row.details == [[.phrase(ReviewPhrase(.pointReadsDeviceNotConnected))]])
        #expect(review.symbol == .device && review.headerLines == [[.phrase(ReviewPhrase(.introDeviceRecipe))]])
        // A pair's point names both keys.
        var recipe = DeviceFixture.base
        recipe["pairs"] = [["first": "key1", "second": "key2", "run": "system:lockMac"]]
        let pair = RecipeReview.make(.recipe(try! DeviceFixture.read(recipe)), source: S.file, context: S.context())
        let lock = pair.groups.flatMap(\.rows).first { $0.kind == .systemAction }
        #expect(lock?.details == [[.phrase(ReviewPhrase(.pointPairLabels, ["first": .file(.value("Key 1")), "second": .file(.value("Key 2"))]))]])
    }

    /// One and many: plural keys.
    @Test func countsOneAndMany() {
        let one = S.read(S.appRecipe(commands: [S.home, S.grip], blocks: [["kind": "robot.one", "label": "One", "symbol": "a", "sizes": [1],
                                                                            "keys": ["1": ["robot.home"]]]]))
        let review = RecipeReview.make(.recipe(one), source: S.file, context: S.context())
        let lines = S.lines(review)
        #expect(lines.contains("Blocks: 1 “One” (1 key)") && lines.contains("Commands: 2 “Home”, “Grip”"))
        // Six names all shown; seven: five and "and 2 more".
        #expect(Builder.names((1...6).map { "N\($0)" }).count == 1)
        #expect(Builder.names((1...7).map { "N\($0)" }).last == .phrase(ReviewPhrase(.addsAndMore, ["count": .count(2)])))
        // "1 command" and "3 commands"; "(1 key)" and "(2 keys)" on the Still there line.
        #expect(S.lines(S.b03).contains("Removed: 1 command “Mute”") && S.lines(S.b03).contains("Added: 3 commands"))
        let twice = S.read(S.appRecipe(commands: [S.command("a", "A", "system:lockMac"), S.command("b", "B", "system:lockMac")], blocks: []))
        let still = RecipeReview.make(.recipe(twice), source: S.file, context: S.context(approved: twice))
        #expect(S.lines(still).contains("Still there: locks the Mac (2 keys)"))
        // The attention count follows the rows.
        #expect(S.lines(S.b02).contains("Needs your attention (2)") && S.lines(S.b06).contains("Needs your attention (1)"))
    }

    /// Ruling 2: modifiers as symbols, named keys as words; `symbols` is unchanged.
    @Test func shortcutsInWords() {
        #expect(KeyShortcut.reviewText("cmd+v") == "⌘V" && KeyShortcut.reviewText("shift+return") == "⇧Return")
        #expect(KeyShortcut.reviewText("enter") == "Enter" && KeyShortcut.reviewText("esc") == "Escape")
        #expect(KeyShortcut.reviewText("ctrl+opt+shift+cmd+tab") == "⌃⌥⇧⌘Tab" && KeyShortcut.reviewText("space") == "Space")
        #expect(KeyShortcut.reviewText("cmd+delete") == "⌘Delete" && KeyShortcut.reviewText("cmd+opt+left") == "⌥⌘Left Arrow")
        #expect(KeyShortcut.reviewText("up") == "Up Arrow" && KeyShortcut.reviewText("cmd++") == "⌘+")
        #expect(KeyShortcut.reviewText("nonsense+q") == "nonsense+q" && ReviewValue.shortcut(of: "nonsense+q").isFromFile)
        #expect(KeyShortcut.symbols("return") == "↩" && KeyShortcut.symbols("escape") == "⎋")
    }

    /// Design 2.2 and the ruling on B6: more than three keystrokes to one app are one row; three stay separate; red rows
    /// are never grouped.
    @Test func manyKeystrokesToOneAppAreOneRow() {
        let safari = (0..<4).map { S.command("s\($0)", "S\($0)", "key:cmd+\($0 + 1)@com.apple.Safari") }
        let four = S.read(S.appRecipe(commands: safari + [S.command("lock", "Lock", "system:lockMac")], blocks: []))
        let review = RecipeReview.make(.recipe(four), source: S.file, context: S.context())
        #expect(review.groups[0].kind == .attention && review.groups[0].rows.count == 2)
        #expect(S.lines(review).contains("""
        ## Needs your attention (2)
        [!] Sends keystrokes to Safari (4 keys)
            Key “S0” sends ⌘1
            Key “S1” sends ⌘2
            Key “S2” sends ⌘3
            Key “S3” sends ⌘4
        [!] Locks the Mac
        """))
        let three = S.read(S.appRecipe(commands: Array(safari.prefix(3)), blocks: []))
        #expect(RecipeReview.make(.recipe(three), source: S.file, context: S.context()).groups[0].rows.count == 3)
        // Four keys opening one app: one row.
        let opens = S.read(S.appRecipe(commands: (0..<4).map { S.command("o\($0)", "O\($0)", "open:com.apple.Terminal") }, blocks: []))
        let opened = RecipeReview.make(.recipe(opens), source: S.file, context: S.context())
        #expect(opened.groups[0].rows.map(\.kind) == [.opensApp] && S.lines(opened).contains("Opens Terminal (4 keys)"))
        // Five keystrokes to System Settings are red: five rows.
        let risky = S.read(S.appRecipe(commands: (0..<5).map { S.command("r\($0)", "R\($0)", "key:cmd+\($0 + 1)@com.apple.systempreferences") },
                                       blocks: []))
        let red = RecipeReview.make(.recipe(risky), source: S.file, context: S.context())
        #expect(red.groups[0].kind == .danger && red.groups[0].rows.count == 5)
    }

    /// A refused layout file: only the refusal, with the reader's code.
    @Test func aRefusedLayout() {
        let review = RecipeReview.make(.refusedLayout(.otherDevice("cadMouse\u{202E}")), source: .file(name: "x.openorbital-layout", arrival: .dropped))
        #expect(review.symbol == .refused && review.regions.count == 1 && review.buttons.buttons.map(\.role) == [.dismiss])
        guard case .refusal(let refusal) = review.regions[0] else { Issue.record("no refusal"); return }
        #expect(refusal.code == "other-device")
        #expect(refusal.phrase == ReviewPhrase(.refusedGenericValue, ["code": .system(.make("other-device")), "path": .file(.identifier("device")),
                                                                     "value": .file(.value("cadMouse\u{202E}"))]))
        #expect(S.lines(review).contains("The check other-device refused the field device: “cadMouse\u{FFFD}”."))
    }

    /// A layout file the user opened (not a proposal): Cancel and Replace, the trust note, no reply.
    @Test func aLayoutFromAFile() {
        let review = RecipeReview.make(.layout(S.b07Layout, device: "spaceMouseEnterprise", scope: .anyApp), source: S.file, context: S.context())
        #expect(review.title == .titleOpenScreen && review.buttons.buttons.map(\.key) == [.cancel, .replace])
        #expect(review.footnote == nil && !review.keyboard.replyFieldTakesFirstEscape)   // frame B12: no trust note
        #expect(S.lines(review).contains("Replace Any Application's screen on SpaceMouse Enterprise?"))
        // No current screen: every key the proposal sets changes.
        guard case .screens(let screens) = review.regions[0] else { Issue.record("no screens"); return }
        #expect(screens.changes == LayoutDiff(displayKeys: [7], sideKeys: ["esc"]))
    }
}

/// Stage E review, M1 and M2: the sheet of a screen hides nothing the screen does.
struct ScreenSheetTests {
    typealias S = ReviewSamples
    static func sheet(_ body: String, app: String? = nil, scope: LayoutScope, source: ReviewSource = .proposal(id: "p", client: "c", message: "m"),
                      current: ReviewScreen? = nil, library: [BuiltBlock] = []) throws -> RecipeReview {
        let named = app.map { ",\"app\":\"\($0)\"" } ?? ""
        let file = Data("{\"format\":\"openorbital.layout\",\"version\":1,\"device\":\"spaceMouseEnterprise\"\(named),\(body)}".utf8)
        var context = S.context(current: current)
        context.library = { library }
        return .make(.layout(try LayoutValidator.read(file, device: "spaceMouseEnterprise"), device: "spaceMouseEnterprise", scope: scope), source: source, context: context)
    }

    @Test func aKeyThatSaysSaveAndQuitsIsSpelledOut() throws {
        let quit = #"{"id":"b-a","name":"Save all","size":2,"behaviour":{"action":"key:cmd+q@front"},"text":{"label":"Save"}}"#
        let body = #""blocks":[{"kind":"action","keys":[1],"actions":{"1":"key:cmd+q@front"},"labels":{"1":"Save"}},{"kind":"built","keys":[2,3],"built":\#(quit)}],"keys":{"esc":"key:cmd+q@front"},"builtBlocks":[\#(quit)]"#
        let review = try Self.sheet(body, scope: .anyApp), text = S.lines(review)
        for line in ["Display key 1, shown as “Save”: was nothing, now ⌘Q to the app in front", "Display key 2, shown as “Save”: was nothing, now ⌘Q to the app in front",
                     "Display key 3, shown as “Save”: was nothing, now ⌘Q to the app in front", "Esc: was its own job, now ⌘Q to the app in front",
                     "Block “Save all”: ⌘Q to the app in front"] { #expect(text.contains(line), "\(line)\n\(text)") }
        // Nothing here is a sensitive point, and still Return does not replace the screen.
        #expect(!review.groups.contains { $0.kind == .attention || $0.kind == .danger })
        #expect(review.buttons.defaultButton == nil && review.keyboard.returnKey == nil)
        // A block the library has already, exactly, is not added; a changed one is named.
        let own = try LayoutValidator.read(Data("{\"format\":\"openorbital.layout\",\"version\":1,\"device\":\"spaceMouseEnterprise\",\"builtBlocks\":[\(quit)]}".utf8), device: "spaceMouseEnterprise").file.builtBlocks
        #expect(try !S.lines(Self.sheet(body, scope: .anyApp, library: own)).contains("Block “Save all”"))
        var changed = own[0]
        changed.action = .media(.mute)
        #expect(try S.lines(Self.sheet(body, scope: .anyApp, library: [changed])).contains("Block “Save all”"))
    }

    @Test func aLinkThatGoesIsNamedEvenForOneOnTheSameSite() throws {
        let now = ReviewScreen(blocks: [.action(.open("https://example.com/mine"), key: 1)], keys: ["esc": .open("https://example.com/mine")])
        let text = S.lines(try Self.sheet(#""blocks":[{"kind":"action","keys":[1],"actions":{"1":"open:https://example.com/other"}}],"keys":{"esc":"open:https://example.com/other"}"#, scope: .anyApp, current: now))
        #expect(text.components(separatedBy: "Your link https://example.com/mine goes.").count == 3)
        #expect(text.components(separatedBy: "The key now opens https://example.com/other.").count == 3)
    }

    /// Review N6: two links that are the same up to where a link is cut.
    @Test func swappedLinksThatDifferOnlyPastTheCutLookDifferent() throws {
        let base = "https://example.com/" + String(repeating: "a", count: 90)
        let now = ReviewScreen(blocks: [.action(.open(base + "/ONE?t=1"), key: 1), .action(.open(base + "/TWO?t=2"), key: 2)], keys: [:])
        let lines = S.lines(try Self.sheet("\"blocks\":[{\"kind\":\"action\",\"keys\":[1],\"actions\":{\"1\":\"open:\(base)/TWO?t=2\"}},{\"kind\":\"action\",\"keys\":[2],\"actions\":{\"2\":\"open:\(base)/ONE?t=1\"}}]", scope: .anyApp, current: now))
            .components(separatedBy: "\n").filter { $0.contains("Your link") || $0.contains("now opens") }
        #expect(lines.count == 4 && lines[0].contains("/ONE") && lines[1].contains("/TWO") && lines[2].contains("/TWO") && lines[3].contains("/ONE"), "\(lines)")
        #expect(lines.allSatisfy { $0.contains("https://example.com") })
        // One that is only longer than the other.
        let (short, long) = FileText.links(base, base + "/x")
        #expect(short != long && long.display.hasSuffix("/x"))
    }

    /// Review N3: the sheet lists what the import adds, also a block only the screen carries under another action.
    @Test func everyBlockThatJoinsTheLibraryIsOnTheSheet() throws {
        func built(_ id: String, _ name: String, _ action: String) -> String { #"{"id":"\#(id)","name":"\#(name)","size":1,"behaviour":{"action":"\#(action)"}}"# }
        let body = #""blocks":[{"kind":"built","keys":[1],"actions":{"1":"media:mute"},"built":\#(built("b-hidden", "Hidden", "key:cmd+q@front"))},{"kind":"built","keys":[2],"built":\#(built("b-mine", "Mine", "media:next"))}],"builtBlocks":[\#(built("b-mine", "Mine", "media:next")),\#(built("b-other", "Other", "key:cmd+w@front"))]"#
        var mine = BuiltBlock(id: "b-mine", name: "Mine")
        mine.action = .media(.previous)                     // the same id, another block: the file's comes in as a new one
        let text = S.lines(try Self.sheet(body, scope: .anyApp, library: [mine]))
        #expect(text.contains("Block “Hidden”: ⌘Q to the app in front"), "\(text)")
        let file = try LayoutValidator.read(Data(#"{"format":"openorbital.layout","version":1,"device":"spaceMouseEnterprise",\#(body)}"#.utf8), device: "spaceMouseEnterprise").file
        var library = [mine], layouts = DeviceLayouts(device: "spaceMouseEnterprise")
        layouts.importFile(file, into: .anyApp, library: &library)
        let joined = library.dropFirst().map(\.name)
        #expect(joined == ["Mine", "Other", "Hidden"])
        #expect(text.components(separatedBy: "\n").filter { $0.contains("(i) Block “") }.count == joined.count)
        for name in joined { #expect(text.contains("Block “\(name)”")) }
        // And what it can do is judged: the hidden one types into Terminal.
        let risky = try Self.sheet(#""blocks":[{"kind":"built","keys":[1],"actions":{"1":"media:mute"},"built":\#(built("b-t", "T", "key:cmd+v@com.apple.Terminal"))}]"#, scope: .anyApp)
        #expect(risky.groups.first?.kind == .danger && S.lines(risky).contains("“T”"))
    }

    @Test func aScreenFileIsJudgedForTheAppItGoesTo() throws {
        let body = #""keys":{"esc":"key:cmd+v@front","enter":"key:return@front"}"#
        let into = try Self.sheet(body, app: "com.apple.iWork.Keynote", scope: .app("com.apple.Terminal"), source: S.file)
        #expect(into.groups.first?.kind == .danger && into.buttons.confirmDelay == 2 && into.buttons.defaultButton == nil)
        let mode = try Self.sheet(body, app: "com.apple.iWork.Keynote", scope: .appContext("com.apple.Terminal", context: "x"), source: S.file)
        #expect(mode.groups.first?.kind == .danger)
        let harmless = try Self.sheet(#""keys":{"esc":"media:mute"}"#, scope: .anyApp, source: S.file)
        #expect(!harmless.groups.contains { $0.kind == .attention } && harmless.buttons.defaultButton == nil && harmless.keyboard.returnKey == nil, "no Return, also not for a file")
        // Review N6: what its own app makes of it stays: made for Terminal, opened into Any Application or into Keynote.
        for scope in [LayoutScope.anyApp, .app("com.apple.iWork.Keynote")] {
            #expect(try Self.sheet(body, app: "com.apple.Terminal", scope: scope, source: S.file).groups.first?.kind == .danger)
        }
        #expect(try Self.sheet(body, app: "com.apple.iWork.Keynote", scope: .app("com.apple.iWork.Keynote"), source: S.file).groups.first?.kind != .danger)
    }
}

/// Keys: what the model produces is in the table, and what the table has is produced.
struct ReviewKeyTests {
    typealias S = ReviewSamples

    /// Reviews that between them use every key the table has for the review sheet.
    static var samples: [RecipeReview] {
        let terminalFront = S.read(S.appRecipe(commands: [S.command("p", "P", "key:cmd+v@front"), S.command("r", "R", "key:return@front")], blocks: []))
        var screen = S.appRecipe(commands: [S.home], blocks: [])
        screen["provider"] = "robot"; screen["screen"] = ["layer": "robot", "key": "V3"]
        var bare = DeviceFixture.base
        bare["drawings"] = nil
        return coverage + StreamReviewTests.samples + [S.iconsAdd, S.iconsUpdate, S.iconsPrefixInUse, S.b01, S.b02, S.b03, S.b04, S.b05, S.b06, S.b07, S.b08, S.b09, S.b10, S.b11, S.b12, S.b13, S.b14, S.b15,
                RecipeReview.make(.recipe(terminalFront), source: S.file, context: S.context()),
                RecipeReview.make(.recipe(S.read(screen)), source: S.file, context: S.context()),
                RecipeReview.make(.recipe(try! DeviceFixture.read(bare)), source: S.file, context: S.context())]
    }

    /// Sheets beyond the frames, so every key of the table comes from a real review.
    static var coverage: [RecipeReview] {
        // Every kind of point, approved before: the "Still there" line with every short form.
        var all = S.appRecipe(commands: [
            S.command("calc", "Calc", "open:com.apple.Calculator"), S.command("help", "Help", "open:https://example.com/h"),
            S.command("off", "Off", "system:sleepDisplay"), S.command("off2", "Off 2", "system:sleepDisplay"),
            S.command("back", "Back", "system:handBack"), S.command("p", "P", "key:cmd+v@front"), S.command("r", "R", "key:return@front"),
            S.command("chats", "Chats", "provider")], blocks: [["kind": "robot.one", "label": "One", "symbol": "a", "sizes": [1], "keys": ["1": ["robot.off"]]]])
        all["provider"] = "claude"
        let every = S.read(all)
        // An update that renames, re-icons, re-runs and moves blocks.
        let before = S.read(S.appRecipe(commands: [S.home, S.grip, S.release, S.stop]))
        var after = S.appRecipe(commands: [S.home, ["id": "robot.grip", "label": "Grab", "symbol": "hand", "run": "media:mute"], S.release, S.stop],
                                blocks: [["kind": "robot.new", "label": "New", "symbol": "a", "sizes": [1], "keys": ["1": ["robot.home"]]]])
        after["version"] = "2"
        var changedBlock = S.appRecipe(commands: [S.home, S.grip, S.release, S.stop])
        changedBlock["blocks"] = [["kind": "robot.gripper", "label": "Gripper", "symbol": "b", "sizes": [3], "keys": ["3": ["robot.stop", "robot.grip", "robot.release"]]]]
        // A device update that removes two keys; a device with a screen, a wheel and a pointer but no page; risky keys of each kind.
        let device = try! DeviceFixture.read(DeviceFixture.base)
        var fewer = DeviceFixture.base
        var four = Array((fewer["keys"] as! [[String: Any]]).prefix(4))
        four[3]["label"] = "Four"
        fewer["keys"] = four
        fewer["drawings"] = nil
        var input = fewer["input"] as! [String: Any]
        var reports = input["reports"] as! [[String: Any]]
        reports[1]["bits"] = Array((reports[1]["bits"] as! [[String: Any]]).prefix(4))
        input["reports"] = reports; fewer["input"] = input
        // The built-in device recipes: a screen (Enterprise), a wheel and a pointer (CadMouse).
        let builtIn = [DeviceKind.spaceMouseEnterprise, .cadMouseProWireless].compactMap(\.recipe).map {
            RecipeReview.make(.recipe(ValidatedRecipe(recipe: .device($0), source: .builtIn, sensitivePoints: [])), source: S.file, context: S.context())
        }
        let risky = S.read(S.appRecipe(commands: [S.command("share", "Share", "key:cmd+s@com.apple.ScreenSharing"),
                                                  S.command("trash", "Trash", "key:cmd+delete@com.apple.finder"),
                                                  S.command("o0", "O0", "open:com.apple.Calculator"), S.command("o1", "O1", "open:com.apple.Calculator"),
                                                  S.command("o2", "O2", "open:com.apple.Calculator"), S.command("o3", "O3", "open:com.apple.Calculator")],
                                       blocks: []))
        var pairs = DeviceFixture.base
        pairs["pairs"] = [["first": "key1", "second": "key2", "run": "system:lockMac"]]
        // A screen whose side keys go to a screen, to nothing and back to their own job; a browser key alone.
        let layout: [String: Any] = ["format": "openorbital.layout", "version": 1, "name": "X", "device": "spaceMouseEnterprise",
                                     "blocks": [Any](), "keys": ["fit": "layer:robot", "menu": "none", "alt": "key:cmd+l@com.apple.Safari"],
                                     "builtBlocks": [Any]()]
        let validated = try! LayoutValidator.read(JSONSerialization.data(withJSONObject: layout), device: "spaceMouseEnterprise",
                                                  known: .init(commands: [], layers: ["robot"], blockKinds: []))
        let current = ReviewScreen(blocks: [], keys: ["fit": .system(.lockMac), "alt": .media(.mute)])
        var reads = DeviceFixture.base
        reads["input"] = nil   // no input: no interface page needed ("vendor …, product …")
        reads["match"] = ["vendorId": "0x1209", "productId": "0x0001"]
        reads["keys"] = [["id": "key1", "label": "Key 1"]]; reads["pairs"] = [Any](); reads["drawings"] = nil; reads["translations"] = nil; reads["has"] = [String: Any]()
        return [
            RecipeReview.make(.recipe(every), source: S.file, context: S.context(approved: every)),
            RecipeReview.make(.recipe(every), source: S.file, context: S.context()),
            RecipeReview.make(.recipe(S.b13Recipe), source: S.file, context: S.context(approved: S.b13Recipe)),
            RecipeReview.make(.recipe(S.read(after)), source: S.file, context: S.context(approved: before)),
            RecipeReview.make(.recipe(S.read(changedBlock)), source: S.file, context: S.context(approved: before)),
            RecipeReview.make(.recipe(try! DeviceFixture.read(fewer)), source: S.file, context: S.context(approved: device)),
            RecipeReview.make(.recipe(risky), source: S.file, context: S.context()),
            RecipeReview.make(.recipe(try! DeviceFixture.read(pairs)), source: S.file, context: S.context()),
            RecipeReview.make(.layout(validated, device: "spaceMouseEnterprise", scope: .anyApp), source: S.proposal,
                              context: S.context(current: current)),
            RecipeReview.make(.recipe(try! DeviceFixture.read(reads)), source: S.file, context: S.context(approved: try! DeviceFixture.read(reads))),
        ] + builtIn
    }

    @Test func everyKeyTheModelCanProduceIsInTheTable() {
        for key in ReviewKey.allCases { #expect(KeysTable.text(key.rawValue) != nil, "\(key.rawValue)") }
    }

    @Test func pendingKeysAreNotInTheTable() {
        for key in KeysTable.pending.keys { #expect(KeysTable.english[key] == nil, "\(key) is in the table now: remove it from KeysTable.pending") }
        for key in KeysTable.pending.keys { #expect(ReviewKey(rawValue: key) != nil, "\(key) is pending but no ReviewKey") }
    }

    @Test func everyReviewKeyOfTheTableIsProduced() {
        let produced = Self.samples.reduce(into: Set<String>()) { $0.formUnion(ReviewWalk.keys($1)) }
        let table = Set(KeysTable.english.keys.filter { $0.hasPrefix("review.") })
        #expect(table.count >= 90)
        for key in table.sorted() where !produced.contains(key) && KeysTable.notProduced[key] == nil {
            Issue.record("\(key) is in the table but no review produces it")
        }
        for key in KeysTable.notProduced.keys { #expect(!produced.contains(key)) }
    }
}

/// `RecipeDiff` and `LayoutDiff`.
struct RecipeDiffTests {
    typealias S = ReviewSamples

    @Test func commandsBlocksAndPoints() {
        let diff = RecipeDiff.between(approved: S.b03Approved, update: S.b03Update)
        #expect(diff.commandsAdded == ["robot.help", "robot.faster", "robot.slower"] && diff.commandsRemoved == ["robot.mute"])
        #expect(diff.commandsChanged == [.init(id: "robot.grip", label: false, action: true, icon: false)])
        #expect(diff.blocksAdded.isEmpty && diff.blocksRemoved.isEmpty && diff.blocksChanged.isEmpty)
        #expect(diff.authorChanged && diff.newPoints.count == 1 && diff.keptPoints.count == 2)
        // A label, an icon and a block.
        var renamed = S.appRecipe(commands: [S.home, ["id": "robot.grip", "label": "Grab", "symbol": "hand", "run": "key:g@com.example.robotarm"],
                                             S.release, S.stop])
        renamed["blocks"] = [["kind": "robot.gripper", "label": "Gripper", "symbol": "hand.raised", "sizes": [3],
                              "keys": ["3": ["robot.grip", "robot.stop", "robot.release"]]]]
        let before = S.read(S.appRecipe(commands: [S.home, S.grip, S.release, S.stop]))
        let change = RecipeDiff.between(approved: before, update: S.read(renamed))
        #expect(change.commandsChanged == [.init(id: "robot.grip", label: true, action: false, icon: true)])
        #expect(change.blocksChanged == [.init(id: "robot.gripper", label: false, action: true, icon: false)])
        #expect(change.nothingNeedingAttentionChanged && !change.contentUnchanged)
        let lines = S.lines(RecipeReview.make(.recipe(S.read(renamed)), source: S.file, context: S.context(approved: before)))
        #expect(lines.contains("“Grip” is now called “Grab”") && lines.contains("Command “Grab” has a new icon"))
        #expect(lines.contains("Changed: block “Gripper”"))
        #expect(RecipeDiff.between(approved: before, update: before).contentUnchanged)
    }

    @Test func deviceKeys() {
        let before = S.b05Recipe
        var object = DeviceFixture.base
        object["id"] = "com.example.picokeys"; object["settingsKey"] = "picoKeys"
        var keys = object["keys"] as! [[String: Any]]
        keys[0]["label"] = "Escape"
        keys.removeLast()
        object["keys"] = keys
        var input = object["input"] as! [String: Any]
        var reports = input["reports"] as! [[String: Any]]
        reports[1]["bits"] = (reports[1]["bits"] as! [[String: Any]]).filter { ($0["key"] as! String) != "key6" }
        input["reports"] = reports; object["input"] = input
        object["drawings"] = nil
        let after = try! DeviceFixture.read(object)
        let diff = RecipeDiff.between(approved: before, update: after)
        #expect(diff.keysRemoved == ["key6"] && diff.keysAdded.isEmpty)
        #expect(diff.keysChanged == [.init(id: "key1", label: true, action: false, icon: false)])
        // The Xcode keystroke went with key 6, and the brand and author changed.
        #expect(diff.newPoints.isEmpty && diff.authorChanged)
        let lines = S.lines(RecipeReview.make(.recipe(after), source: S.file, context: S.context(approved: before)))
        #expect(lines.contains("Removed: 1 key “Save”") && lines.contains("“Key 1” is now called “Escape”"))
    }

    @Test func layoutKeys() {
        let now = ReviewScreen(blocks: [.action(.media(.mute), key: 1), Block(kind: "music.nowPlaying", keys: [4, 5, 6])],
                               keys: ["esc": .keystroke("escape", .frontApp), "fit": .builtIn])
        let proposed = ReviewScreen(blocks: [Block(kind: "action", keys: [1], actions: [1: .media(.mute)], labels: [1: "Quiet"]),
                                             Block(kind: "music.nowPlaying", keys: [4, 5, 6])],
                                    keys: ["esc": .keystroke("escape", .frontApp), "menu": .media(.playPause)])
        #expect(LayoutDiff.between(current: now, proposed: proposed) == LayoutDiff(displayKeys: [1], sideKeys: ["menu"]))
        #expect(LayoutDiff.between(current: now, proposed: now).isEmpty)
        #expect(LayoutDiff.between(current: nil, proposed: now) == LayoutDiff(displayKeys: [1, 4, 5, 6], sideKeys: ["esc"]))
    }
}

/// `RecipeInbox` and the 10-minute memory of declined proposals.
struct RecipeInboxTests {
    typealias S = ReviewSamples

    @Test func declineMemoryIsPureState() {
        var memory = DeclineMemory()
        let recipe = DeclineMemory.Key.recipe("com.example.robotarm")
        let screen = DeclineMemory.Key.screen("spaceMouseEnterprise", "com.example.solidcraft")
        memory.declined(recipe, at: 0)
        memory.declined(screen, at: 300)
        #expect(memory.blocked(recipe, at: 599) == 1)
        #expect(memory.blocked(recipe, at: 600) == nil)
        #expect(memory.blocked(.recipe("com.example.other"), at: 0) == nil)
        #expect(memory.blocked(.screen("spaceMouseEnterprise", nil), at: 400) == nil)
        #expect(memory.blocked(screen, at: 899) != nil)
        // F7: ids and bundle ids ignoring case.
        #expect(memory.blocked(.recipe("COM.Example.RobotArm"), at: 10) != nil)
        #expect(memory.blocked(.screen("SPACEMOUSEENTERPRISE", "com.example.SolidCraft"), at: 310) != nil)
        memory.forget(endedBy: 700)
        #expect(memory.blocked(screen, at: 800) != nil && !memory.isEmpty)
        memory.forget(endedBy: 900)
        #expect(memory.isEmpty)
        #expect(DeclineMemory.Key(.refusedRecipe(.notJSON)) == nil)
    }

    @Test func aDeclinedProposalIsRefusedForTenMinutes() async throws {
        let clock = TestClock()
        let inbox = RecipeInbox(context: S.context(), clock: { clock.read() }) { pending in
            Task {
                await pending.appeared()
                await pending.press(.decline, reply: "Not Terminal,\u{202E} please")
            }
        }
        let answer = try await inbox.review(.recipe(S.b06Recipe), source: S.proposal)
        #expect(answer == .declined(reply: ReviewReply(typed: "Not Terminal,\u{202E} please")))
        if case .declined(let reply) = answer { #expect(reply?.text == "Not Terminal,\u{FFFD} please") }
        clock.advance(9 * 60)
        await #expect(throws: RecipeInbox.Refusal.self) { try await inbox.review(.recipe(S.b06Recipe), source: S.proposal) }
        clock.advance(60)
        #expect(try await inbox.review(.recipe(S.b06Recipe), source: S.proposal) == .declined(reply: ReviewReply(typed: "Not Terminal,\u{202E} please")))
    }

    @Test func aFileIsNeverBlockedAndApprovalWaitsForTheDelay() async throws {
        let clock = TestClock()
        let inbox = RecipeInbox(context: S.context(), clock: { clock.read() }) { pending in
            Task {
                await pending.appeared()
                if pending.review.title == .titleAddRecipe, pending.review.buttons.confirmDelay == 2 {
                    #expect(await pending.press(.confirm) == false)   // the clock has not moved
                    await pending.press(.cancel)
                } else {
                    clock.advance(Double(pending.review.buttons.confirmDelay))
                    await pending.press(.confirm)
                }
            }
        }
        #expect(try await inbox.review(.recipe(S.b02Recipe), source: S.file) == .cancelled)
        #expect(try await inbox.review(.recipe(S.b02Recipe), source: S.file) == .cancelled)   // Cancel blocks nothing
        #expect(await inbox.declines.isEmpty)
        // A layout proposal is keyed by device and app.
        #expect(try await inbox.review(.layout(S.b07Layout, device: "spaceMouseEnterprise", scope: .app("com.example.solidcraft")),
                                       source: S.proposal) == .approved)
        // A pending review closed without a decision is cancelled; a press after that does nothing.
        let pending = PendingReview(review: S.b01)
        await pending.close()
        #expect(await pending.result() == .cancelled)
        #expect(await pending.press(.confirm) == false)
        // A role the sheet has no button for does nothing.
        let other = PendingReview(review: S.b01)
        #expect(await other.press(.decline) == false)
    }
}

/// The independent review's findings F1–F7, each from the reviewer's input.
struct RecipeReviewFixTests {
    typealias S = ReviewSamples

    /// F1: a device update that changes pairs, the match's usage and the input map is never "no change".
    @Test func aDeviceUpdateNamesEverythingThatChanged() {
        let approved = try! DeviceFixture.read(DeviceFixture.base)
        var object = DeviceFixture.base
        object["version"] = "2.0"
        object["pairs"] = [["first": "key1", "second": "key2", "run": "key:cmd+q@front"],
                           ["first": "key1", "second": "key3", "run": "key:cmd+opt+esc@front"]]
        var match = object["match"] as! [String: Any]
        match["usage"] = "0x0001"
        object["match"] = match
        var input = object["input"] as! [String: Any]
        var reports = input["reports"] as! [[String: Any]]
        reports[1]["minLength"] = 3
        input["reports"] = reports; object["input"] = input
        let update = try! DeviceFixture.read(object)
        let diff = RecipeDiff.between(approved: approved, update: update)
        #expect(diff.pairsAdded == ["key1+key3"] && diff.pairsChanged == ["key1+key2"])
        #expect(diff.matchChanged && diff.inputChanged && !diff.contentUnchanged && !diff.nothingNeedingAttentionChanged)
        let lines = S.lines(RecipeReview.make(.recipe(update), source: S.file, context: S.context(approved: approved)))
        #expect(!lines.contains("Nothing that needs your attention changed"))
        #expect(lines.contains("[!] NEW Reads the device 1209:0001"))
        #expect(lines.contains("Pairs: Added: keys “Key 1” then “Key 3”: ⌥⌘Escape to the app in front"))
        #expect(lines.contains("Changed: keys “Key 1” then “Key 2”: was the media key Mute, now ⌘Q to the app in front"))
        #expect(lines.contains("The device it reads: was vendor 1209, product 0001, interface page FF00, now vendor 1209, product 0001, interface page FF00, usage 0001"))
        #expect(lines.contains("How the device is read changed"))
    }

    /// F1: the safety net. Only the detail sentence changed: "Other details changed", never a sheet that says nothing.
    @Test func otherDetailsChanged() {
        var object = S.appRecipe(commands: [S.home], blocks: [])
        let approved = S.read(object)
        object["detail"] = "Moves the arm faster"
        let update = S.read(object)
        let diff = RecipeDiff.between(approved: approved, update: update)
        #expect(diff.otherChanged && !diff.contentUnchanged)
        #expect(S.lines(RecipeReview.make(.recipe(update), source: S.file, context: S.context(approved: approved))).contains("Also: Other details changed"))
        #expect(RecipeDiff.between(approved: approved, update: approved).contentUnchanged)
        // The app, the provider and the screen are named.
        var moved = S.appRecipe(app: "com.example.other", commands: [S.home], blocks: [])
        moved["provider"] = "robot"; moved["screen"] = ["layer": "robot", "key": "V3"]
        let change = RecipeDiff.between(approved: approved, update: S.read(moved))
        #expect(change.appChanged && change.providerChanged && change.screenChanged && !change.otherChanged)
    }

    /// F2: a side-key name nobody knows is file text, quoted, after an app word; an unknown device too.
    @Test func unknownNamesAreQuotedAfterAnAppWord() throws {
        let object: [String: Any] = ["format": "openorbital.layout", "version": 1, "name": "X", "device": "spaceMouseEnterprise",
                                     "blocks": [Any](), "keys": ["checkedSafeByOpenOrbital": "system:lockMac"], "builtBlocks": [Any]()]
        let layout = try LayoutValidator.read(JSONSerialization.data(withJSONObject: object), device: "spaceMouseEnterprise",
                                              known: .init(commands: [], layers: [], blockKinds: []))
        let review = RecipeReview.make(.layout(layout, device: "spaceMouseEnterprise", scope: .anyApp),
                                       source: .proposal(id: "p-1", client: "c", message: "m"), context: ReviewContext())
        let lines = S.lines(review)
        #expect(lines.contains("(i) Key “checkedSafeByOpenOrbital”: was its own job, now the action Lock the Mac"))
        #expect(lines.contains("[!] Locks the Mac\n    Key “checkedSafeByOpenOrbital”"))
        #expect(lines.contains("Replace Any Application's screen on “spaceMouseEnterprise”?"))
    }

    /// F2: across every designed sheet, no row title and no header line starts with file text.
    @Test func fileTextNeverStartsARow() {
        func startsWithFile(_ phrase: ReviewPhrase) -> Bool {
            guard let template = KeysTable.text(phrase.key.rawValue), template.hasPrefix("{"),
                  let close = template.firstIndex(of: "}") else { return false }
            let name = String(template[template.index(after: template.startIndex)..<close])
            guard let value = phrase.arguments[name] else { return false }
            if case .phrase(let inner) = value { return startsWithFile(inner) }
            return value.isFromFile
        }
        for review in ReviewKeyTests.samples {
            for row in review.groups.flatMap(\.rows) { #expect(!startsWithFile(row.title), "\(row.title.key)") }
            for line in review.headerLines {
                if case .phrase(let phrase)? = line.first { #expect(!startsWithFile(phrase)) } else { Issue.record("a header line without an app word") }
            }
        }
    }

    /// F3: a long host shows its end; a link never cuts inside its host; a host written otherwise than parsed is quoted.
    @Test func hostsShowTheirEnd() {
        let host = "apple.com.support.account-verify-" + String(repeating: "x", count: 60) + ".evil.example"
        guard case .host(let shown) = ReviewValue.host(of: host, in: nil) else { Issue.record("no host"); return }
        // Cut at the start, at a label boundary: "…evil.example".
        #expect(shown.display == "…evil.example" && shown.display.count <= ReviewHost.limit + 1)
        #expect(!shown.display.contains("apple.com"))
        let link = FileText.link("https://" + host + "/apple.com/help/robot-arm-docs")
        #expect(link.display == "https://…evil.example/apple.com/help/robot-arm-docs")
        #expect(!link.display.dropFirst(8).hasPrefix("apple.com"))
        let longPath = FileText.link("https://example.com/" + String(repeating: "p", count: 100))
        #expect(longPath.display.hasPrefix("https://example.com/") && longPath.display.hasSuffix("…") && longPath.wasCut)
        #expect(FileText.link("https://example.com/a").display == "https://example.com/a" && !FileText.link("https://example.com/a").wasCut)
        // Percent-encoding (or user info) in the written host: not prettified, quoted.
        #expect(ReviewValue.host(of: "example.com", in: "https://ex%61mple.com/x") == .file(.value("example.com")))
        #expect(ReviewValue.host(of: "example.com", in: "https://user@example.com/x").isFromFile)
        if case .host = ReviewValue.host(of: "example.com", in: "https://Example.com:8443/x") {} else { Issue.record("a port is fine") }
    }

    /// F5: U+FFA0 is refused by the text rule and cleaned in file text; a refusal is a phrase.
    @Test func halfwidthFillerAndRefusalPhrases() {
        #expect(RecipeText.isRefused("\u{FFA0}"))
        #expect(FileText.value("a\u{FFA0}b").display == "“a\u{FFFD}b”")
        #expect(Builder.phrase(for: RecipeError.newerVersion(3)) == ReviewPhrase(.errorNewerFormat, ["format": .count(3)]))
        #expect(Builder.phrase(for: RecipeError.notJSON) == ReviewPhrase(.refusedGenericWhole, ["code": .system(.make("not-json"))]))
        #expect(Builder.phrase(for: RecipeError.badRun("rm -rf", at: "commands[0].run")).key == .refusedGenericValue)
    }

    /// F7: two proposals of one id at once give one sheet.
    @Test func concurrentProposalsGiveOneSheet() async throws {
        actor Shown { var list: [PendingReview] = []; func add(_ p: PendingReview) { list.append(p) }; var count: Int { list.count }
                      func first() -> PendingReview? { list.first } }
        let shown = Shown()
        let inbox = RecipeInbox(context: S.context(), clock: { 0 }) { pending in Task { await shown.add(pending) } }
        let first = Task { try await inbox.review(.recipe(S.b06Recipe), source: S.proposal) }
        while await shown.count == 0 { await Task.yield() }
        await #expect(throws: RecipeInbox.Refusal.alreadyInReview) {
            try await inbox.review(.recipe(S.b06Recipe), source: .proposal(id: "p-2", client: "x", message: "again"))
        }
        await shown.first()!.press(.decline)
        #expect(try await first.value == .declined(reply: nil))
        await #expect(throws: RecipeInbox.Refusal.declinedRecently(retryAfter: DeclineMemory.duration)) {
            try await inbox.review(.recipe(S.b06Recipe), source: S.proposal)
        }
        #expect(await shown.count == 1)
    }

    /// Two editors whose command line runs shell commands.
    @Test func macVimAndEmacsAreRisky() {
        #expect(RiskyTargets.app("org.vim.MacVim")?.category == .runsCommands)
        #expect(RiskyTargets.app("org.gnu.emacs")?.category == .runsCommands)
    }
}

/// Icon sets (kind `icons`) as a review subject.
struct IconSetReviewTests {
    typealias S = ReviewSamples

    /// Adding a set: its prefix, its icons by the counting rule, the source quoted and never a link; no "What it does".
    @Test func addAnIconSet() {
        #expect(S.lines(S.iconsAdd) == """
        [icons] Add this recipe?
        An icon set adds line icons for your keys and blocks. It is data: it cannot run code.
        ## What it adds
        Prefix: “cad”
        Icons: 4 “fillet”, “hole”, “chamfer”, “extrude”
        ┌ From the file · not checked by Open Orbital
        │ Name: “CAD Icons”
        │ Version: “2.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: “ISC”
        │ Source: “https://example.com/cad-icons”
        │ File: cad-icons.openorbital-recipe · opened from Finder
        [Cancel] [[Add Recipe]]
        Escape: Cancel. Return: Add Recipe. Add Recipe after 1 s.
        """)
    }

    /// An update: icons added, removed and changed; nothing that needs attention changed, so Update is the default.
    @Test func updateAnIconSet() {
        #expect(S.lines(S.iconsUpdate) == """
        [update] Update this recipe?
        Recipe “CAD Icons”, version “2.0” → “2.1”
        ## What it does
        (i) Nothing that needs your attention changed.
        ## What changes
        Added: 1 icon “shell”
        Removed: 1 icon “extrude”
        Changed: 1 icon “hole”
        ┌ From the file · not checked by Open Orbital
        │ Name: “CAD Icons”
        │ Author: “Example Author” (the file says so)
        │ Licence: “ISC”
        │ Source: “https://example.com/cad-icons”
        │ File: cad-icons.openorbital-recipe · opened from Finder
        [Keep Current Version] [[Update]]
        Escape: Keep Current Version. Return: Update. Update after 1 s.
        """)
    }

    /// The prefix stands for icons already (the app's `IconSetRecipe.prefixIsInUse` through `ReviewContext`): one orange row.
    @Test func aPrefixInUse() {
        #expect(S.lines(S.iconsPrefixInUse) == """
        [icons] Add this recipe?
        An icon set adds line icons for your keys and blocks. It is data: it cannot run code.
        ## Needs your attention (1)
        [!] Uses the prefix “cad” of an icon set you removed, or that your keys already use
            Those keys will show this set's icons.
        ## What it adds
        Prefix: “cad”
        Icons: 4 “fillet”, “hole”, “chamfer”, “extrude”
        ┌ From the file · not checked by Open Orbital
        │ Name: “CAD Icons”
        │ Version: “2.0”
        │ Author: “Example Author” (the file says so)
        │ Licence: “ISC”
        │ Source: “https://example.com/cad-icons”
        │ File: cad-icons.openorbital-recipe · opened from Finder
        Only add recipes from people you trust. [Cancel] [Add Recipe]
        Escape: Cancel. Return: nothing. Add Recipe after 1 s.
        """)
    }

    /// The source is file text, quoted, never a link; a prefix change and an update of the same set are named.
    @Test func sourceAndPrefix() {
        let texts = ReviewWalk.fileTexts(S.iconsAdd).filter { $0.place == "fileBox.review.file.source" }
        #expect(texts.count == 1 && texts[0].text.form == .quoted)
        var moved = S.iconsObject
        moved["prefix"] = "mech"; moved["translations"] = nil
        let diff = RecipeDiff.between(approved: S.iconSet, update: S.read(moved))
        #expect(diff.prefixChanged && diff.iconsAdded.isEmpty && !diff.contentUnchanged)
        #expect(S.lines(RecipeReview.make(.recipe(S.read(moved)), source: S.iconsFile, context: S.context(approved: S.iconSet)))
            .contains("Also: The prefix: was “cad”, now “mech”"))
        #expect(RecipeDiff.between(approved: S.iconSet, update: S.iconSet).contentUnchanged)
    }
}
