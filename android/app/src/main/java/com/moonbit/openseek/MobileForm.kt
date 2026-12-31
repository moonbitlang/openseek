package com.moonbit.openseek

import org.json.JSONObject

internal data class FormControl(
    val id: String,
    val label: String,
    val enabled: Boolean,
    val danger: Boolean,
    val selected: Boolean = false,
    val badge: String? = null,
)
internal data class FormOption(val id: String, val label: String, val selected: Boolean)
internal enum class FormFieldInput { TEXT, SEARCH, NUMBER, URL, MULTILINE, PASSWORD }

internal data class ArchiveFilter(val id: String, val label: String, val value: String)
internal data class ArchiveRow(
    val id: String, val title: String, val badge: String?, val open: FormControl?, val actions: List<FormControl>,
)
internal data class ArchiveGroup(val id: String, val title: String, val rows: List<ArchiveRow>)
internal data class ArchiveConfirmation(
    val title: String, val message: String, val cancel: FormControl, val confirm: FormControl,
)
internal data class ArchiveSection(
    val summary: List<String>,
    val empty: String?,
    val filter: ArchiveFilter?,
    val groups: List<ArchiveGroup>,
    val confirmation: ArchiveConfirmation?,
)

internal sealed interface FormItem {
    data class Navigation(val title: String, val close: FormControl) : FormItem
    data class Section(val title: String) : FormItem
    data class Badge(val title: String) : FormItem
    data class Text(val title: String, val detail: String, val error: Boolean) : FormItem
    data class Notice(val title: String, val error: Boolean) : FormItem
    data class Button(
        val id: String, val title: String, val detail: String, val enabled: Boolean, val danger: Boolean,
    ) : FormItem
    data class SkillCard(
        val title: String, val preview: Button, val badge: Badge?, val progress: Text?,
        val primary: Button?, val menu: List<Button>,
    ) : FormItem
    data class Toggle(
        val id: String, val title: String, val detail: String, val enabled: Boolean, val on: Boolean,
    ) : FormItem
    data class Field(
        val id: String, val title: String, val detail: String, val input: FormFieldInput,
        val enabled: Boolean, val value: String?, val hasValue: Boolean,
    ) : FormItem
    data class Picker(
        val id: String, val title: String, val detail: String, val enabled: Boolean, val options: List<FormOption>,
    ) : FormItem
    data class Link(val title: String, val url: String) : FormItem
    data class FileImport(
        val id: String, val title: String, val enabled: Boolean, val maxBytes: Int, val tooLarge: String,
    ) : FormItem
    data class Share(val title: String, val copy: String, val value: String, val copied: String) : FormItem
    data class Archive(val title: String, val archive: ArchiveSection) : FormItem
    data class Document(val title: String, val detail: String, val copy: String, val value: String) : FormItem
}

internal data class FormPage(val token: String, val items: List<FormItem>) {
    val navigation = items.firstOrNull() as? FormItem.Navigation
    val notices = items.filterIsInstance<FormItem.Notice>()

    companion object {
        fun decode(data: JSONObject?): FormPage? = runCatching {
            val obj = requireNotNull(data)
            val items = obj.objects("items", ::decodeItem)
            require(items.isNotEmpty())
            FormPage(obj.id("token"), items)
        }.getOrNull()
    }
}

private fun decodeControl(obj: JSONObject): FormControl {
    val danger = when (obj.text("kind")) {
        "button" -> false
        "destructive" -> true
        else -> error("Unknown form control")
    }
    return FormControl(obj.id(), obj.text("label"), obj.bool("enabled"), danger)
}

private fun decodeItem(obj: JSONObject): FormItem = with(obj) {
    val title = text("title")
    // The compact protocol fixtures omit empty subtitles and default styling flags.
    fun detail() = if (has("detail")) text("detail") else ""
    when (text("kind")) {
        "navigation" -> FormItem.Navigation(title, decodeControl(getJSONObject("close")))
        "section" -> FormItem.Section(title)
        "badge" -> FormItem.Badge(title)
        "text" -> FormItem.Text(title, detail(), has("error") && bool("error"))
        "notice" -> FormItem.Notice(title, bool("error"))
        "button" -> FormItem.Button(id(), title, detail(), bool("enabled"), has("danger") && bool("danger"))
        "skillCard" -> {
            fun optional(key: String) = if (isNull(key)) null else decodeItem(getJSONObject(key))
            FormItem.SkillCard(
                title, decodeItem(getJSONObject("preview")) as FormItem.Button,
                optional("badge") as FormItem.Badge?, optional("progress") as FormItem.Text?,
                optional("primary") as FormItem.Button?, objects("menu") { decodeItem(it) as FormItem.Button },
            )
        }
        "toggle" -> FormItem.Toggle(id(), title, detail(), bool("enabled"), bool("on"))
        "field" -> {
            val input = when (text("input")) {
                "text" -> FormFieldInput.TEXT
                "search" -> FormFieldInput.SEARCH
                "number" -> FormFieldInput.NUMBER
                "url" -> FormFieldInput.URL
                "multiline" -> FormFieldInput.MULTILINE
                "password" -> FormFieldInput.PASSWORD
                else -> error("Unknown form field input")
            }
            val value = if (input == FormFieldInput.PASSWORD) null else text("value")
            FormItem.Field(id(), title, detail(), input, bool("enabled"), value, value?.isNotEmpty() ?: bool("hasValue"))
        }
        "picker" -> FormItem.Picker(id(), title, detail(), bool("enabled"), objects("options") {
            FormOption(it.id(), it.text("label"), it.bool("selected"))
        })
        "link" -> FormItem.Link(title, text("url"))
        "file" -> FormItem.FileImport(
            id(), title, bool("enabled"), (get("maxBytes") as Int).also { require(it >= 0) }, text("tooLarge"),
        )
        "share" -> FormItem.Share(title, text("copy"), text("value"), text("copied"))
        "archive" -> FormItem.Archive(title, decodeArchive(getJSONObject("archive")))
        "document" -> FormItem.Document(title, text("detail"), text("copy"), text("value"))
        else -> error("Unknown form item")
    }
}

private fun decodeArchive(obj: JSONObject): ArchiveSection = with(obj) {
    val summary = getJSONArray("summary")
    ArchiveSection(
        summary = List(summary.length()) { summary.get(it) as String },
        empty = nullableText("empty"),
        filter = optionalObject("filter")?.let { ArchiveFilter(it.id(), it.text("label"), it.text("value")) },
        groups = objects("groups") { group ->
            ArchiveGroup(group.id(), group.text("title"), group.objects("rows") { row ->
                ArchiveRow(
                    row.id(), row.text("title"), row.nullableText("badge"),
                    row.optionalObject("open")?.let(::decodeControl), row.objects("actions", ::decodeControl),
                )
            })
        },
        confirmation = optionalObject("confirmation")?.let {
            ArchiveConfirmation(
                it.text("title"), it.text("message"),
                decodeControl(it.getJSONObject("cancel")), decodeControl(it.getJSONObject("confirm")),
            )
        },
    )
}
