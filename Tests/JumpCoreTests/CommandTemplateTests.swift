import Testing
@testable import JumpCore

@Suite struct CommandTemplateTests {
    let download = CommandTemplate.builtIn[0]

    @Test func fillsTheConnectionAndQuotesOnlyWhatNeedsIt() {
        #expect(download.fields.map(\.name) == ["Remote file", "Save to"])
        #expect(download.render(alias: "bs-portal-prod", values: ["Remote file": "/var/www/storage/logs/laravel.log"])
            == "scp bs-portal-prod:/var/www/storage/logs/laravel.log ~/Downloads/")
        #expect(download.render(alias: "web", values: ["Remote file": "/tmp/it's here.sql", "Save to": "~/My Dumps/"])
            == #"scp web:'/tmp/it'\''s here.sql' ~/'My Dumps/'"#)
    }

    @Test func leavesMissingFieldsVisibleAndIncomplete() {
        #expect(download.render(alias: "web", values: [:]) == "scp web:{Remote file} ~/Downloads/")
        #expect(!download.isComplete(values: [:]))
        #expect(download.isComplete(values: ["Remote file": "/a"]))
    }

    @Test func readsCustomTemplatesOnePerLine() {
        let custom = CommandTemplate.custom("DB dump: ssh {alias} mysqldump {Database} > {Save to=~/dump.sql}\nnonsense\n")
        #expect(custom.map(\.name) == ["DB dump"])
        #expect(custom[0].fields.map(\.name) == ["Database", "Save to"])
    }
}
