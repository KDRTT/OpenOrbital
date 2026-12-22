import Foundation

// The review sheet's content as data (docs/history/DESIGN-stage-B.md 2 and 11, step B6): what the sheet says, as translation
// keys with typed arguments. The view only draws it. Every sentence is a key (`ReviewKey`, the wording of
// docs/STAGE-B-KEYS.md); every value a file supplied is a `FileText`. English lives in the language lookup (stage C), and
// for tests and logs in `ReviewText`. Stored names (`ReviewKey` raw values, `ReviewRow.Kind`) never change.

/// Every text the review sheet's model can produce. The raw values are the translation keys of docs/STAGE-B-KEYS.md.
/// Keys marked "not in the table yet" are needed by the model and wait for the designer (`ReviewKeyTests` lists them).
public enum ReviewKey: String, CaseIterable, Hashable, Sendable {
    // Buttons
    case cancel = "common.button.cancel"
    case ok = "common.button.ok"
    case addRecipe = "review.button.addRecipe"
    case dontAdd = "review.button.dontAdd"
    case update = "review.button.update"
    case keepCurrent = "review.button.keepCurrent"
    case replace = "review.button.replace"
    case dontReplace = "review.button.dontReplace"

    // Titles, intros, header lines
    case titleAddRecipe = "review.title.addRecipe"
    case titleUpdateRecipe = "review.title.updateRecipe"
    case titleRefused = "review.title.refused"
    case titleRecipeFromAssistant = "review.title.recipeFromAssistant"
    case titleScreenFromAssistant = "review.title.screenFromAssistant"
    /// Not in the table yet: a layout file the user opened that has a sensitive point (design 11.2).
    case titleOpenScreen = "review.title.openScreen"
    case introAppRecipe = "review.intro.appRecipe"
    case introDeviceRecipe = "review.intro.deviceRecipe"
    case queuePosition = "review.queue.position"
    case sourceAssistant = "review.source.assistant"
    case updateRecipeLine = "review.update.recipeLine"
    case layoutQuestion = "review.layout.question"
    /// Not in the table yet: the question for one mode's screen of an app ("Open a Screen File…" on a mode).
    case layoutQuestionMode = "review.layout.questionMode"

    // Regions
    case sectionWhatItDoes = "review.section.whatItDoes"
    case sectionAttention = "review.section.attention"
    case sectionWhatItAdds = "review.section.whatItAdds"
    case sectionWhatChanges = "review.section.whatChanges"
    case riskyHeader = "review.risky.header"
    case updateNewHeader = "review.update.newHeader"
    case updateNewTag = "review.update.newTag"
    case layoutSideKeys = "review.layout.sideKeys"
    case layoutNow = "review.layout.now"
    case layoutProposed = "review.layout.proposed"
    case trustNote = "review.trustNote"

    // Rows
    case noneTitle = "review.none.title"
    case noneDetail = "review.none.detail"
    case riskyPasteAndRunTitle = "review.risky.pasteAndRun.title"
    case riskyPasteAndRunKeys = "review.risky.pasteAndRun.keys"
    case riskyPasteAndRunWhy = "review.risky.pasteAndRun.why"
    /// Not in the table yet: the browser chain (design 11.3 "Can open whatever address is on your clipboard in Safari").
    case riskyOpenAddressTitle = "review.risky.openAddress.title"
    /// Not in the table yet.
    case riskyOpenAddressWhy = "review.risky.openAddress.why"
    /// Not in the table yet: one key of a chain that is not exactly one paste and one Return key.
    case riskyChainStep = "review.risky.chainStep"
    /// Not in the table yet: any other keystroke to a risky app (design 11.3 "Types into Terminal. …").
    case riskyTypesIntoTitle = "review.risky.typesInto.title"
    /// Not in the table yet: why, per category of `RiskyTargets`.
    case riskyWhyRunsCommands = "review.risky.why.runsCommands"
    case riskyWhySecurity = "review.risky.why.security"
    case riskyWhyRemoteControl = "review.risky.why.remoteControl"
    case riskyWhyDeletesFiles = "review.risky.why.deletesFiles"
    case riskyWhyBrowser = "review.risky.why.browser"
    case pointKeystrokeOtherApp = "review.point.keystrokeOtherApp"
    case pointKeystrokeToApp = "review.point.keystrokeToApp"
    case pointOpensWebPage = "review.point.opensWebPage"
    /// Not in the table yet: an `http:` link (layouts only, design 11.2).
    case pointOpensWebPageUnencrypted = "review.point.opensWebPageUnencrypted"
    /// Not in the table yet: design 2.2 "Opens Terminal".
    case pointOpensApp = "review.point.opensApp"
    /// Not in the table yet: design 11.2 "Starts an email to someone@example.com".
    case pointStartsEmail = "review.point.startsEmail"
    case pointLocksMac = "review.point.locksMac"
    /// Not in the table yet: design 2.2 "Turns the display off".
    case pointSleepsDisplay = "review.point.sleepsDisplay"
    /// Not in the table yet: design 2.2 "Gives the device back to 3DxWare".
    case pointHandsBack = "review.point.handsBack"
    case pointReadsDevice = "review.point.readsDevice"
    case pointReadsDeviceConnected = "review.point.readsDevice.connected"
    /// Not in the table yet: design 2.2 "Not connected now".
    case pointReadsDeviceNotConnected = "review.point.readsDevice.notConnected"
    /// Not in the table yet: design 2.2 "Names the driver “xyz”, which this version of Open Orbital does not have".
    case pointUnknownDriver = "review.point.unknownDriver"
    /// Not in the table yet: design 2.2 "Its screen, lights and battery will not work."
    case pointUnknownDriverDetail = "review.point.unknownDriver.detail"
    /// Not in the table yet: an added recipe names a provider built into the app.
    case pointUsesBuiltInPart = "review.point.usesBuiltInPart"
    /// Not in the table yet: an added recipe replaces one that comes with the app (`replaces`), and what that means.
    case pointReplacesBuiltIn = "review.point.replacesBuiltIn"
    case pointReplacesBuiltInDetail = "review.point.replacesBuiltIn.detail"
    /// Not in the table yet: a file names a recipe to replace that is not Open Orbital's own for its app.
    case pointReplacesNothing = "review.point.replacesNothing"
    case pointAuthorChanged = "review.point.authorChanged"
    case pointKeyLabel = "review.point.keyLabel"
    case pointKeyLabelDefault = "review.point.keyLabelDefault"
    /// Not in the table yet: a device recipe's pair (hold one key, press another).
    case pointPairLabels = "review.point.pairLabels"
    /// Not in the table yet: a layout's built block in its library.
    case pointBlockLabel = "review.point.blockLabel"
    /// Not in the table yet: more than three keystrokes to one app in one row (design 2.2 "Sends keystrokes to Safari
    /// (3 keys)"), each key on a line under it.
    case pointKeystrokesGrouped = "review.point.keystrokesGrouped"
    /// Not in the table yet: more than three keys that open one app, in one row.
    case pointOpensAppGrouped = "review.point.opensAppGrouped"
    /// Not in the table yet: one key of a grouped row and its shortcut.
    case pointKeyAndShortcut = "review.point.keyAndShortcut"
    /// In the designs' registry, not in the table: paste and Return to the app in front (a grey note).
    case noteFrontPasteRun = "review.note.frontPasteRun"
    case updateStillThere = "review.update.stillThere"
    /// Not in the table yet: an update whose sensitive points are all approved already.
    case updateNothingNew = "review.update.nothingNew"
    case updateUnavailableNote = "review.update.unavailableNote"
    case layoutSideKeyChange = "review.layout.sideKeyChange"
    /// A layout for no app in particular (the settings' own key).
    case anyApp = "settings.configure.anyApp"

    // Short forms on the "Still there" line (not in the table yet; design 2.5 "sends ⌘K to Safari (1 key)")
    case shortSendsTo = "review.short.sendsTo"
    case shortOpensApp = "review.short.opensApp"
    case shortOpensWebPage = "review.short.opensWebPage"
    case shortStartsEmail = "review.short.startsEmail"
    case shortLocksMac = "review.short.locksMac"
    case shortSleepsDisplay = "review.short.sleepsDisplay"
    case shortHandsBack = "review.short.handsBack"
    case shortReadsDevice = "review.short.readsDevice"
    case shortUnknownDriver = "review.short.unknownDriver"
    case shortUsesBuiltInPart = "review.short.usesBuiltInPart"
    case shortReplacesBuiltIn = "review.short.replacesBuiltIn"
    case shortFrontPasteRun = "review.short.frontPasteRun"
    case shortKeyCount = "review.short.keyCount"

    // What it adds
    case addsForApp = "review.adds.forApp"
    case addsNotInstalled = "review.adds.notInstalled"
    case addsCommands = "review.adds.commands"
    case addsBlocks = "review.adds.blocks"
    case addsScreen = "review.adds.screen"
    case addsNone = "review.adds.none"
    /// Not in the table yet: the recipe brings its own screen, shown with a key.
    case addsScreenOnKey = "review.adds.screenOnKey"
    case addsAndMore = "review.adds.andMore"
    case addsBlockKeys = "review.adds.blockKeys"
    case addsDevice = "review.adds.device"
    case addsDeviceIDs = "review.adds.deviceIds"
    /// Not in the table yet: a device recipe whose match names no usage page.
    case addsDeviceIDsNoPage = "review.adds.deviceIdsNoPage"
    case addsKeys = "review.adds.keys"
    case addsHas = "review.adds.has"
    /// Not in the table yet: one key per part (the table's `review.adds.capabilities` names them `review.capability.*`).
    case capabilityKeys = "review.capability.keys"
    case capabilityScreen = "review.capability.screen"
    case capabilityCap = "review.capability.cap"
    case capabilityWheel = "review.capability.wheel"
    case capabilityPointer = "review.capability.pointer"
    case capabilityLights = "review.capability.lights"
    case capabilityBattery = "review.capability.battery"
    /// Not in the table yet: what the device lacks, one key per part (the table's `review.adds.notHas` is one sample).
    case capabilityNoScreen = "review.capability.noScreen"
    case capabilityNoCap = "review.capability.noCap"
    /// Not in the table yet: "({parts})" around what the device lacks.
    case addsLacks = "review.adds.lacks"
    case addsDrawing = "review.adds.drawing"
    case addsDrawingValue = "review.adds.drawingValue"
    case addsSettings = "review.adds.settings"
    case addsStoredAs = "review.adds.storedAs"

    // What changes
    case diffAdded = "review.diff.added"
    case diffRemoved = "review.diff.removed"
    case diffChanged = "review.diff.changed"
    case diffBlocks = "review.diff.blocks"
    case diffNoChange = "review.diff.noChange"
    case diffCommandCount = "review.diff.commandCount"
    /// Not in the table yet: a device update counts keys.
    case diffKeyCount = "review.diff.keyCount"
    case diffChangedRun = "review.diff.changedRun"
    /// Not in the table yet: a changed action that is not one keystroke to one app before and after.
    case diffChangedAction = "review.diff.changedAction"
    /// Not in the table yet: design 2.5 "“Grip” is now called “Grab”".
    case diffRenamed = "review.diff.renamed"
    /// Not in the table yet: a command's or key's icon changed.
    case diffIconChanged = "review.diff.iconChanged"
    /// Not in the table yet: blocks added, removed, changed (one line each).
    case diffBlockAdded = "review.diff.blockAdded"
    case diffBlockRemoved = "review.diff.blockRemoved"
    case diffBlockChanged = "review.diff.blockChanged"

    // Actions described in app words (not in the table yet; `review.layout.escapeToFront` is one sample of them)
    case actionKeystroke = "review.action.keystroke"
    case actionKeystrokeToFront = "review.action.keystrokeToFront"
    case actionMedia = "review.action.media"
    case actionOpenApp = "review.action.openApp"
    case actionOpenLink = "review.action.openLink"
    /// Not in the table yet (stage E review): a `mailto:` link is no web page.
    case actionEmail = "review.action.email"
    case actionCommand = "review.action.command"
    case actionScreen = "review.action.screen"
    case actionSystem = "review.action.system"
    case actionProvider = "review.action.provider"
    case actionBuiltIn = "review.action.builtIn"
    case actionNothing = "review.action.nothing"

    // The file box
    case fileHeader = "review.file.header"
    case fileHeaderProposal = "review.file.headerProposal"
    case fileName = "review.file.name"
    case fileVersion = "review.file.version"
    case fileAuthor = "review.file.author"
    case fileAuthorClaim = "review.file.authorClaim"
    case fileLicence = "review.file.licence"
    case fileNoLicence = "review.file.noLicence"
    case fileAbout = "review.file.about"
    case fileBrand = "review.file.brand"
    case fileFile = "review.file.file"
    case fileSeparator = "review.file.separator"
    case arrivalFinder = "review.arrival.finder"
    case arrivalDropped = "review.arrival.dropped"
    case arrivalFolder = "review.arrival.folder"
    case arrivalAddDevice = "review.arrival.addDevice"

    // A proposal
    case assistantHeader = "review.assistant.header"
    case replyLabel = "review.reply.label"
    case replyPlaceholder = "review.reply.placeholder"

    // A refusal
    case refusedNothingAdded = "review.refused.nothingAdded"
    case errorAppNotAllowed = "error.recipe.appNotAllowed"
    case errorNewerFormat = "error.recipe.newerFormat"
    /// A recipe of a well-formed kind this version does not know (`RecipeError.isNewerKind`).
    case errorNewerKind = "error.recipe.newerKind"
    /// Not in the table yet: the refused file's name after an app word ("File: robot-arm.openorbital-recipe").
    case refusedFile = "review.refused.file"
    /// Not in the table yet: a refusal the table has no sentence for: its code, the field, the value (quoted).
    case refusedGeneric = "review.refused.generic"
    case refusedGenericValue = "review.refused.genericValue"
    case refusedGenericWhole = "review.refused.genericWhole"
    /// Not in the table yet: a device recipe from a file, until stage D (the contract's sentence).
    case refusedDeviceRecipeLater = "review.refused.deviceRecipeLater"
    /// Not in the table yet: a recipe's details, read only, on the General page ("Added on 13 December 2026").
    case detailsAddedOn = "review.details.addedOn"

    // Not in the table yet (review fixes, F1): what each command, key and pair does; what else an update changes.
    case addsCommandDoes = "review.adds.commandDoes"
    case addsKeyDoes = "review.adds.keyDoes"
    case addsPairs = "review.adds.pairs"
    case addsPairDoes = "review.adds.pairDoes"
    case addsDeviceIDsUsage = "review.adds.deviceIdsUsage"
    case actionKeystrokeToOwnApp = "review.action.keystrokeToOwnApp"
    case diffPairs = "review.diff.pairs"
    case diffPairAdded = "review.diff.pairAdded"
    case diffPairRemoved = "review.diff.pairRemoved"
    case diffPairChanged = "review.diff.pairChanged"
    case diffKeyRenamed = "review.diff.keyRenamed"
    case diffKeyChangedAction = "review.diff.keyChangedAction"
    case diffKeyWorksDifferently = "review.diff.keyWorksDifferently"
    case diffAlso = "review.diff.also"
    case diffMatchChanged = "review.diff.matchChanged"
    case diffInputChanged = "review.diff.inputChanged"
    case diffDriverChanged = "review.diff.driverChanged"
    case diffCapabilitiesChanged = "review.diff.capabilitiesChanged"
    case diffProviderChanged = "review.diff.providerChanged"
    case diffScreenChanged = "review.diff.screenChanged"
    case diffAppChanged = "review.diff.appChanged"
    /// The safety net: the two versions differ in something no other line names.
    case diffOtherDetails = "review.diff.otherDetails"
    // Not in the table yet: icon sets (kind `icons`).
    case introIconSet = "review.intro.iconSet"
    case addsPrefix = "review.adds.prefix"
    case addsIcons = "review.adds.icons"
    case fileSource = "review.file.source"
    case pointTakesIconPrefix = "review.point.takesIconPrefix"
    case pointTakesIconPrefixDetail = "review.point.takesIconPrefix.detail"
    case shortTakesIconPrefix = "review.short.takesIconPrefix"
    // Not in the table yet: app recipe format version 2, the motion stream (stage F).
    case pointMotionInBackground = "review.point.motionInBackground"
    case pointMotionInBackgroundDetail = "review.point.motionInBackground.detail"
    case shortMotionInBackground = "review.short.motionInBackground"
    case addsMotion = "review.adds.motion"
    case addsMotionInFront = "review.adds.motionInFront"
    case addsLiveBlocks = "review.adds.liveBlocks"
    case addsModes = "review.adds.modes"
    case actionStream = "review.action.stream"
    case diffMotionChanged = "review.diff.motionChanged"
    case diffMotionRemoved = "review.diff.motionRemoved"
    case diffModesChanged = "review.diff.modesChanged"
    case addsTeam = "review.adds.team"
    case addsTeamOnly = "review.adds.teamOnly"
    case diffTeamChanged = "review.diff.teamChanged"
    case diffIcons = "review.diff.icons"
    case diffIconCount = "review.diff.iconCount"
    case diffPrefixChanged = "review.diff.prefixChanged"
    // Not in the table yet: language files (kind `language`, stage C).
    case introLanguage = "review.intro.language"
    case addsLanguage = "review.adds.language"
    case addsTranslates = "review.adds.translates"
    case addsTranslatesCore = "review.adds.translatesCore"
    case addsTranslatesNotLoaded = "review.adds.translatesNotLoaded"
    case addsTexts = "review.adds.texts"
    case addsTextCount = "review.adds.textCount"
    case addsTextsUnused = "review.adds.textsUnused"
    case addsRightToLeft = "review.adds.rightToLeft"
    case fileBasedOn = "review.file.basedOn"
    case diffTextCount = "review.diff.textCount"
    // Not in the table yet: the `translations` inside an app or device recipe (stage C).
    case addsTranslations = "review.adds.translations"
    case addsTranslationShown = "review.adds.translationShown"
    case diffTranslationsRemoved = "review.diff.translationsRemoved"
    case diffTranslationChanged = "review.diff.translationChanged"
    case diffTranslationRemoved = "review.diff.translationRemoved"
    case addsTextByKey = "review.adds.textByKey"
    case pointPlaceAndShortcut = "review.point.placeAndShortcut"
    case addsAllTexts = "review.adds.allTexts"
    case addsTextsGuarded = "review.adds.textsGuarded"
    case addsOverrides = "review.adds.overrides"
    case addsOverridesFrom = "review.adds.overridesFrom"
    case pointChangesAppTexts = "review.point.changesAppTexts"
    case pointChangesAppTextsDetail = "review.point.changesAppTexts.detail"
    case shortChangesAppTexts = "review.short.changesAppTexts"
    case pointChangesBuiltInTexts = "review.point.changesBuiltInTexts"
    case pointChangesBuiltInTextsDetail = "review.point.changesBuiltInTexts.detail"
    case shortChangesBuiltInTexts = "review.short.changesBuiltInTexts"

    /// Not in the table yet (F2): a side key whose name the device recipe does not know (the name is file text, so an
    /// app word comes first).
    case layoutSideKeyChangeUnnamed = "review.layout.sideKeyChangeUnnamed"
    // Not in the table yet (stage E review, M1): every display key a screen changes, the library blocks it adds, and a link
    // of the user's that goes.
    case layoutDisplayKeys = "review.layout.displayKeys"
    case layoutDisplayKeyChange = "review.layout.displayKeyChange"
    case layoutDisplayKeyChangeLabelled = "review.layout.displayKeyChangeLabelled"
    case layoutBlockItself = "review.layout.blockItself"
    case layoutLibrary = "review.layout.library"
    case layoutLibraryBlock = "review.layout.libraryBlock"
    case layoutLinkGoes = "review.layout.linkGoes"
    case layoutLinkNow = "review.layout.linkNow"
    // Not in the table yet (2026-12-20): a version 2 screen file, all the screens of one app on one sheet.
    case titleOpenScreens = "review.title.openScreens"
    // The screens Open Orbital brings itself (2026-12-22).
    case addScreens = "review.button.addScreens"
    case arrivalBuiltIn = "review.arrival.builtIn"
    case titleScreensFromAssistant = "review.title.screensFromAssistant"
    case layoutSetQuestion = "review.layoutSet.question"
    case layoutSetOwnReplaces = "review.layoutSet.ownReplaces"
    case layoutSetOwnAdds = "review.layoutSet.ownAdds"
    case layoutSetModeReplaces = "review.layoutSet.modeReplaces"
    case layoutSetModeAdds = "review.layoutSet.modeAdds"
    case layoutSetNoChange = "review.layoutSet.noChange"
    case layoutSetWhereOwn = "review.layoutSet.whereOwn"
    case layoutSetWhereMode = "review.layoutSet.whereMode"

    // The import sheet (frames I01–I03, step B11), from the table.
    case importTitle = "import.title"
    case importMadeBy = "import.madeBy"
    case importIntro = "import.intro"
    case importSectionGroups = "import.section.groups"
    case importGroupGeneral = "import.group.general"
    case importGroupGeneralDetail = "import.group.general.detail"
    case importGroupDeviceDetail = "import.group.device.detail"
    case importGroupCadMouseDetail = "import.group.cadMouse.detail"
    case importGroupBlocks = "import.group.blocks"
    case importGroupBlocksDetail = "import.group.blocks.detail"
    case importGroupRecipes = "import.group.recipes"
    case importGroupRecipesDetail = "import.group.recipes.detail"
    case importGroupShortcuts = "import.group.shortcuts"
    case importGroupShortcutsDetail = "import.group.shortcuts.detail"
    case importEffectReplaces = "import.effect.replaces"
    case importEffectAdds = "import.effect.adds"
    case importEffectKeeps = "import.effect.keeps"
    case importRiskyWhere = "import.risky.where"
    case importPointRecipe = "import.point.recipe"
    case importPointOpensWebPage = "import.point.opensWebPage"
    case importSectionLeftOut = "import.section.leftOut"
    case importLeftOutRecipe = "import.leftOut.recipe"
    case importLeftOutSettings = "import.leftOut.settings"
    case importLeftOutNever = "import.leftOut.never"
    case importButtonImport = "import.button.import"
    case importButtonUndo = "import.button.undo"
    case importDoneTitle = "import.done.title"
    case importDoneBody = "import.done.body"
    case done = "common.button.done"
    case backupReasonBeforeImport = "backup.reason.beforeImport"
    case backupReasonBeforeConversion = "backup.reason.beforeConversion"
    case backupReasonBeforeRemove = "backup.reason.beforeRemove"
    case backupReasonBeforeUpdate = "backup.reason.beforeUpdate"
    case backupsTitle = "backups.title"
    case backupsIntro = "backups.intro"
    case backupsRestore = "backups.button.restore"
    case backupsShowInFinder = "backups.button.showInFinder"

    // The import sheet: not in the table yet (step B11; proposed English in the tests' `KeysTable.pending`).
    case importFileName = "import.fileName"
    case importRiskyWhereRecipe = "import.risky.whereRecipe"
    case importRiskyWhereBlocks = "import.risky.whereBlocks"
    case importPartDevice = "import.part.device"
    case importPartBlocks = "import.part.blocks"
    case importPartShortcuts = "import.part.shortcuts"
    case importWherePinnedKey = "import.where.pinnedKey"
    case importWhereSideKey = "import.where.sideKey"
    case importWhereButton = "import.where.button"
    /// Not in the table yet: a button the device's recipe names.
    case importWhereNamedButton = "import.where.namedButton"
    case importWhereScreenKey = "import.where.screenKey"
    case importPointKeyToFront = "import.point.keyToFront"
    case importPointClaudeShortcut = "import.point.claudeShortcut"
    case importGroupOtherDeviceDetail = "import.group.otherDevice.detail"
    case importRecipesAskLater = "import.recipes.askLater"
    case importLeftOutDeviceRecipe = "import.leftOut.deviceRecipe"
    case importLeftOutNotBackedUp = "import.leftOut.notBackedUp"
    case importLeftOutBadSettings = "import.leftOut.badSettings"
    case importLeftOutUnknownFields = "import.leftOut.unknownFields"
    case importLeftOutNewerSettings = "import.leftOut.newerSettings"
    case importLeftOutUnknownFiles = "import.leftOut.unknownFiles"
    case importLeftOutBadShortcuts = "import.leftOut.badShortcuts"
    case importDoneImported = "import.done.imported"
    case importDoneLeftOut = "import.done.leftOut"
    case importDoneRecipesWaiting = "import.done.recipesWaiting"
    case importUndone = "import.undone"
    case importUndoneRestored = "import.undone.restored"
    case importUndoneChangedSince = "import.undone.changedSince"
    case importUndoneShortcuts = "import.undone.shortcuts"
    case importUndoneCancelled = "import.undone.cancelled"
    case importUndoneKept = "import.undone.kept"
    case importDoneRecipesStay = "import.done.recipesStay"
    case importRefusedNewerSettings = "import.refused.newerSettings"
    case importRefusedTitle = "import.refused.title"
    case importRefusedNewer = "import.refused.newer"
    case importErrorNoBackup = "import.error.noBackup"
    case importErrorReason = "import.error.reason"
    case importErrorStale = "import.error.stale"
    case importErrorNotWritten = "import.error.notWritten"
    case importErrorShortcuts = "import.error.shortcuts"
    case importErrorNothingChosen = "import.error.nothingChosen"
    case importErrorUndoGone = "import.error.undoGone"
    case restoreTitle = "restore.title"
    case exportFailed = "export.failed"
    case settingsNewerReadOnly = "settings.newer.readOnly"

    // Lists, and the names inside values (the language lookup's)
    case listComma = "review.list.comma"
    case listDot = "review.list.dot"
    case mediaPlayPause = "action.media.playPause"
    case mediaNext = "action.media.next"
    case mediaPrevious = "action.media.previous"
    case mediaVolumeUp = "action.media.volumeUp"
    case mediaVolumeDown = "action.media.volumeDown"
    case mediaMute = "action.media.mute"
    case systemLockMac = "action.system.lockMac"
    case systemSleepDisplay = "action.system.sleepDisplay"
    case systemHandBack = "action.system.handBack"
    case keyReturn = "shortcut.key.return"
    case keyEnter = "shortcut.key.enter"
    case keyEscape = "shortcut.key.escape"
    case keyTab = "shortcut.key.tab"
    case keySpace = "shortcut.key.space"
    case keyDelete = "shortcut.key.delete"
    case keyLeft = "shortcut.key.left"
    case keyRight = "shortcut.key.right"
    case keyUp = "shortcut.key.up"
    case keyDown = "shortcut.key.down"

    /// The key that names a media key.
    public static func media(_ key: MediaKey) -> ReviewKey {
        switch key {
        case .playPause: .mediaPlayPause
        case .next: .mediaNext
        case .previous: .mediaPrevious
        case .volumeUp: .mediaVolumeUp
        case .volumeDown: .mediaVolumeDown
        case .mute: .mediaMute
        }
    }

    /// The key that names a system action.
    public static func system(_ action: SystemAction) -> ReviewKey {
        switch action {
        case .lockMac: .systemLockMac
        case .sleepDisplay: .systemSleepDisplay
        case .handBack: .systemHandBack
        }
    }
}

/// A keyboard shortcut as the review sheet writes it: the modifiers as the Mac's symbols, then the key, named by a key of
/// the language lookup ("Return") or as its character ("K"). Made only from a parsed `KeyShortcut`.
public struct ReviewShortcut: Hashable, Sendable {
    public enum Key: Hashable, Sendable {
        case named(ReviewKey)
        case character(String)
    }

    /// "⌃⌥⇧⌘", in the Mac's order; empty without modifiers.
    public let modifiers: String
    public let key: Key

    /// Nil for text that is no shortcut.
    init?(_ text: String) {
        guard let shortcut = KeyShortcut(text) else { return nil }
        var out = ""
        if shortcut.modifiers.contains(.control) { out += "⌃" }
        if shortcut.modifiers.contains(.option) { out += "⌥" }
        if shortcut.modifiers.contains(.shift) { out += "⇧" }
        if shortcut.modifiers.contains(.command) { out += "⌘" }
        modifiers = out
        let name = text.hasSuffix("++") ? "+" : String(text.lowercased().split(separator: "+").last ?? "")
        let named: [String: ReviewKey] = ["return": .keyReturn, "enter": .keyEnter, "escape": .keyEscape, "esc": .keyEscape, "tab": .keyTab,
                                          "space": .keySpace, "delete": .keyDelete, "left": .keyLeft, "right": .keyRight, "up": .keyUp,
                                          "down": .keyDown]
        key = named[name].map(Key.named) ?? .character(name.uppercased())
    }
}

/// A link's host as the review sheet shows it (bold, unquoted): plain ASCII as the validator parsed it, shown from its
/// end (the registrable part), cut at the start with "…" past 40 characters. Made only from a parsed link whose written
/// host is the parsed one.
public struct ReviewHost: Hashable, Sendable {
    public static let limit = 40
    public let display: String

    init?(parsed host: String, link: String?) {
        let allowed = host.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".:-[]".unicodeScalars.contains($0)) }
        guard allowed, !host.isEmpty, host.count <= 253 else { return nil }
        // The written host must be the parsed one: anything else (percent-encoding, user info) stays file text.
        if let link {
            guard let written = FileText.authority(of: link), written.lowercased() == host.lowercased() || written.lowercased().hasPrefix(host.lowercased() + ":")
            else { return nil }
        }
        display = FileText.hostTail(host, limit: Self.limit)
    }
}

/// A value inside an app sentence, typed by where it comes from.
public enum ReviewValue: Hashable, Sendable {
    /// From the file, the assistant or the file system: drawn quoted or monospaced, never as app text.
    case file(FileText)
    /// A name from macOS or from the app's own recipes (an app's, device's or key's name): plain.
    case system(SystemText)
    /// An app: its name from macOS when it is installed, else its bundle id (monospaced) and "(not installed)".
    case app(ReviewApp)
    /// A keyboard shortcut drawn by the app: modifiers as symbols, named keys as words ("⌘K", "⇧⌘V", "Return").
    case shortcut(ReviewShortcut)
    /// A link's host in ASCII, as the validator parsed it (set in bold). From the file, but only `[A-Za-z0-9.:-]`.
    case host(ReviewHost)
    /// A number the app counted.
    case count(Int)
    /// USB vendor and product ids, as the app formats them ("1209:0001").
    case deviceIDs(vendor: Int, product: Int)
    /// One 16-bit id as the app formats it ("FF00").
    case hex(Int)
    /// A media key (the language lookup names it).
    case mediaKey(MediaKey)
    /// One of the Mac's or Open Orbital's own actions (the language lookup names it).
    case systemAction(SystemAction)
    /// App text inside app text (an action in app words, a short form).
    case phrase(ReviewPhrase)
    /// Values joined by the language lookup: with ", " (`comma`), " · " (`dot`) or a space (`plain`).
    case list([ReviewValue], ListStyle)
    /// A date the app parsed (a backup's `created`), formatted by the view in the user's locale.
    case date(Date)

    public enum ListStyle: Hashable, Sendable { case comma, dot, plain }

    /// A host from the validator's parse, if it is plain ASCII and is what the link wrote; otherwise quoted file text.
    static func host(of host: String, in link: String?) -> ReviewValue {
        ReviewHost(parsed: host, link: link).map(ReviewValue.host) ?? .file(.value(host))
    }

    /// A shortcut from `KeyShortcut` text; text that is no shortcut stays file text.
    static func shortcut(of keys: String) -> ReviewValue {
        ReviewShortcut(keys).map(ReviewValue.shortcut) ?? .file(.value(keys))
    }

    /// True for a value whose text came from outside the app (a file, an assistant, the file system).
    public var isFromFile: Bool {
        switch self {
        case .file, .host: true
        case .app(let app): app.name == nil
        case .phrase(let phrase): phrase.arguments.values.contains(where: \.isFromFile)
        case .list(let values, _): values.contains(where: \.isFromFile)
        case .system, .shortcut, .count, .deviceIDs, .hex, .mediaKey, .systemAction, .date: false
        }
    }
}

/// An app a recipe or a key names.
public struct ReviewApp: Hashable, Sendable {
    /// Its bundle id as the file wrote it (pattern-checked by the validator), monospaced.
    public let bundleID: FileText
    /// Its name from macOS; nil when it is not installed.
    public let name: SystemText?

    /// Internal: the name must come from the app's lookup (`ReviewContext.appName`), never from a file.
    init(bundleID: String, name: String?) {
        self.bundleID = .identifier(bundleID)
        self.name = name.map(SystemText.make)
    }
}

/// One app sentence: a key and its arguments by placeholder name (`{app}` → "app").
public struct ReviewPhrase: Hashable, Sendable {
    public let key: ReviewKey
    public let arguments: [String: ReviewValue]

    public init(_ key: ReviewKey, _ arguments: [String: ReviewValue] = [:]) { self.key = key; self.arguments = arguments }

    /// Its `{count}`, which chooses the singular or the plural text.
    public var count: Int? { if case .count(let n)? = arguments["count"] { n } else { nil } }
}

/// A line of values in a row: app phrases and values, in reading order.
public typealias ReviewLine = [ReviewValue]

/// A sensitive point, the "nothing needs attention" row, a side-key change or a note.
public struct ReviewRow: Hashable, Sendable {
    /// The app's mark in the warning column. File text can never occupy it.
    public enum Mark: String, Hashable, Sendable {
        /// Red `exclamationmark.octagon.fill`.
        case risky
        /// Orange `exclamationmark.triangle.fill`.
        case warning
        /// Grey info mark (never a green check: the app never vouches for a file).
        case info
        /// No mark; the column stays empty (a grey note, the "Still there" line).
        case none
    }

    /// What the row is. Stable names.
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case pasteAndRun, openAddress, typesIntoRiskyApp
        case keystrokeToOtherApp, opensApp, opensLink, startsEmail, systemAction, readsDevice, unknownDriver, usesBuiltInPart, takesIconPrefix, changesAppTexts
        case replacesBuiltIn
        case receivesMotionInBackground, changesBuiltInTexts
        case pasteAndRunInFront
        case authorChanged, stillThere, nothingNew, nothingNeeded, sideKeyChange, unavailableKey
        case displayKeyChange, libraryBlock
    }

    public var kind: Kind
    public var mark: Mark
    /// "New" badge in an update.
    public var isNew: Bool
    /// Always app text: a row never starts with file text.
    public var title: ReviewPhrase
    public var details: [ReviewLine]
}

/// A group of rows with its header.
public struct ReviewGroup: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        /// Red, always first: "Danger: these keys can run commands".
        case danger
        /// Orange: "Needs your attention (n)".
        case attention
        /// An update's new points: "New: needs your attention", then the "Still there" line.
        case newPoints
        /// "What it does": nothing needs attention.
        case whatItDoes
        /// Grey notes, no header.
        case notes
        /// A proposed screen's side keys that change.
        case sideKeys
        /// A screen's display keys that change, and the blocks it adds to the library.
        case displayKeys, library
        /// An update's note about the user's keys that use a removed command.
        case yourKeys
        /// The points of one part of a larger subject, its header naming the part (a backup's recipe, device or Claude
        /// shortcuts: the import sheet, later).
        case part
    }

    public var kind: Kind
    public var header: ReviewPhrase?
    public var rows: [ReviewRow]
}

/// A labelled row of "What it adds", "What changes" or the file box: an app label, then values (one line or stacked).
public struct ReviewField: Hashable, Sendable {
    public var label: ReviewKey
    public var lines: [ReviewLine]
    /// The whole list, closed until the user opens it ("All texts (640)"), when `lines` shows only a part.
    public var more: ReviewMore?

    public init(label: ReviewKey, lines: [ReviewLine], more: ReviewMore? = nil) { self.label = label; self.lines = lines; self.more = more }
}

/// A list the sheet opens on request. Nothing in it is cut.
public struct ReviewMore: Hashable, Sendable {
    public var title: ReviewPhrase
    public var lines: [ReviewLine]
}

/// "What it adds" or "What changes".
public struct ReviewFacts: Hashable, Sendable {
    public var header: ReviewKey
    public var fields: [ReviewField]
}

/// The dashed box with the file's own claims, none of them checked.
public struct ReviewFileBox: Hashable, Sendable {
    public var header: ReviewKey
    public var fields: [ReviewField]
}

/// A proposed screen: the two pictures (drawn by the renderer from the current and the proposed layout) and which of
/// their keys change, so the view can mark them.
public struct ReviewScreens: Hashable, Sendable {
    public var nowCaption: ReviewKey
    public var proposedCaption: ReviewKey
    /// The device's `settingsKey` and the screen it replaces (Any Application, an app or a mode), to find the two layouts.
    public var device: String
    public var scope: LayoutScope
    public var changes: LayoutDiff
}

/// The validator's refusal: the only content of a refused file's sheet.
public struct ReviewRefusal: Hashable, Sendable {
    /// `RecipeError.code` (or the layout reader's code). Stable.
    public var code: String
    /// The field it is about, cut and cleaned (it can hold a name the file chose).
    public var path: FileText?
    /// The sentence: a key with its values (the code, the path, the refused value quoted), like every other row.
    public var phrase: ReviewPhrase
    /// The last line: "Nothing was added."
    public var closing: ReviewKey
}

/// The optional reply to an assistant.
public struct ReviewReplyField: Hashable, Sendable {
    public var label: ReviewKey
    public var placeholder: ReviewKey
    public var limit: Int
}

/// One region of the sheet, in the order the sheet shows them.
public enum ReviewRegion: Hashable, Sendable {
    case points(ReviewGroup)
    case facts(ReviewFacts)
    case screens(ReviewScreens)
    /// The assistant's own message, in its dashed box headed "The assistant wrote:".
    case assistantMessage(header: ReviewKey, message: FileText)
    case fileBox(ReviewFileBox)
    case refusal(ReviewRefusal)
    case reply(ReviewReplyField)
}

/// The sheet's buttons.
public struct ReviewButtons: Hashable, Sendable {
    public enum Role: String, Hashable, Sendable {
        /// Add Recipe, Update, Replace: the approval.
        case confirm
        /// Don't Add, Don't Replace: declines a proposal (the assistant hears it).
        case decline
        /// Cancel, Keep Current Version: closes and changes nothing.
        case cancel
        /// OK on a refusal.
        case dismiss
    }

    public struct Button: Hashable, Sendable {
        public var key: ReviewKey
        public var role: Role
    }

    /// Left to right.
    public var buttons: [Button]
    /// The button Escape presses. Always there.
    public var escape: Role
    /// The default button (Return); nil when anything needs attention.
    public var defaultButton: Role?
    /// Seconds after the sheet appears before the confirm button works: 0 (no confirm button), 1, or 2 with a red row.
    public var confirmDelay: Int
}

/// The keyboard on the sheet.
public struct ReviewKeyboard: Hashable, Sendable {
    /// What Escape does.
    public var escape: ReviewButtons.Role
    /// What Return does; nil: nothing (no default button).
    public var returnKey: ReviewButtons.Role?
    /// In the reply field, the first Escape belongs to the field (it ends editing); the next one presses `escape`.
    public var replyFieldTakesFirstEscape: Bool
}
