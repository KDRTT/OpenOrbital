import Foundation
import Testing
@testable import OpenOrbitalCore

// Stage C: the backup texts go through the lookup. A made-up language is installed on a lookup of the test's own (`withTestLanguage`) for the length of
// one synchronous test and taken away again. Codes and paths never change; only the sentence does.
struct BackupLanguageTests {
    @Test func backupSentencesAreTranslatedAndCodesAreNot() {
        let table = LanguageTable(
            id: "lang.tq.core", language: "tq", languageName: "Testish",
            texts: [
                "error.backup.read.missing": "TQ geen {path}.",
                "error.backup.read.badValue": "TQ {path} {value} niet toegestaan.",
                "error.backup.setting.notStable": "TQ {key} niet terug te lezen.",
                "error.backup.setting.tooMany": "TQ {key} meer dan {limit}.",
                "error.backup.automatic.cannotWrite": "TQ niet geschreven: {why}",
                "backup.group.device": "TQ apparaat {device}",
            ])
        let english = (
            BackupError.missing("recipes").description,
            BackupError.badValue("reason", "x{path}y").description,
            BackupSettingCheck.Refusal.tooMany(256).sentence(key: "“k”"),
            AutomaticBackups.Failure.cannotWrite("disk full").description,
            BackupPlan.Group.device("d").description)
        #expect(english.0 == "The backup has no recipes.")
        #expect(english.1 == "The backup's reason “x{path}y” is not allowed there.")
        #expect(english.2 == "The setting “k” has more than 256 entries; this version of Open Orbital does not accept that.")
        #expect(english.3 == "The backup could not be written: disk full")
        #expect(english.4 == "device d")

        let translated = withTestLanguage(table) {
            (
                BackupError.missing("recipes").description, BackupError.badValue("reason", "x{path}y").description,
                BackupSettingCheck.Refusal.tooMany(256).sentence(key: "“k”"),
                AutomaticBackups.Failure.cannotWrite("disk full").description,
                BackupPlan.Group.device("d").description)
        }

        #expect(translated.0 == "TQ geen recipes.")
        #expect(translated.1 == "TQ reason “x{path}y” niet toegestaan.")   // a value is never filled again
        #expect(BackupError.missing("recipes").code == "missing" && BackupError.missing("recipes").path == "recipes")
        #expect(BackupError.badValue("reason", "x").code == "bad-value" && BackupError.badValue("reason", "x").path == "reason")
        #expect(translated.2 == "TQ “k” meer dan 256.")
        #expect(translated.3 == "TQ niet geschreven: disk full")
        #expect(translated.4 == "TQ apparaat d")
    }
}
