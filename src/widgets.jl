# Small accessible input widgets for Pluto's `@bind`, with real <label>s (screen readers announce them with a name).
# They need no PlutoUI. Each is one outermost element whose `.value` the script sets before dispatching an `input`
# event (Pluto's documented custom-widget pattern); `Base.get` gives the initial value Pluto uses before any click.

function html_escape(s)
    return replace(
        String(s), "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;"
    )
end   # minimal: parentheses etc. stay readable in source

struct AICheckbox
    label::String
    default::Bool
end
"""
    ai_checkbox(paif_cfg, label; default = false)
    ai_checkbox(label; default = false)

A labelled checkbox: `@bind ai_feedback_on ai_checkbox(paif_cfg, "Hints on every question")`. The value is `true` or `false`.
With `paif_cfg`, nothing is shown and the value stays `missing` when no model is available (see [`AIFeedbackConfig`](@ref)).
"""
ai_checkbox(label; default::Bool=false) = AICheckbox(String(label), default)
function ai_checkbox(cfg::AIFeedbackConfig, label; default::Bool=false)
    return ai_features_shown(cfg) ? ai_checkbox(label; default) : Base.Docs.HTML("")
end
Base.get(w::AICheckbox) = w.default

function Base.show(io::IO, ::MIME"text/html", w::AICheckbox)
    return print(
        io,
        """<label class="paif-checkbox" style="display:inline-flex;gap:.4em;align-items:center;cursor:pointer"><input type="checkbox" style="width:24px;height:24px;min-width:24px;min-height:24px;margin:.2em"$(w.default ? " checked" : "")> $(html_escape(w.label))<script>
  const root = currentScript.parentElement
  const input = root.querySelector("input")
  root.value = input.checked
  input.addEventListener("change", () => { root.value = input.checked; root.dispatchEvent(new CustomEvent("input")) })
</script></label>""",
    )
end

struct AIModelPicker
    label::String
    options::Vector{Pair{String,String}}
    default::String
end

"""
    ai_model_picker(paif_cfg; label = "Model")

A labelled drop-down of the instructor's models, for `@bind ai_model ai_model_picker(paif_cfg)`. The value is the model
id. With a single model, or none available, nothing is shown and the value stays `missing` (which means "use the default model").
"""
function ai_model_picker(cfg::AIFeedbackConfig; label="Model")
    options = model_options(cfg)
    length(options) > 1 && ai_features_shown(cfg) || return Base.Docs.HTML("")
    return AIModelPicker(String(label), options, default_model(cfg))
end
Base.get(w::AIModelPicker) = w.default

function Base.show(io::IO, ::MIME"text/html", w::AIModelPicker)
    print(
        io,
        """<label class="paif-model" style="display:inline-flex;gap:.4em;align-items:center">$(html_escape(w.label)): <select>""",
    )
    for (id, text) in w.options
        print(
            io,
            """<option value="$(html_escape(id))"$(id == w.default ? " selected" : "")>$(html_escape(text))</option>""",
        )
    end
    return print(
        io,
        """</select><script>
  const root = currentScript.parentElement
  const select = root.querySelector("select")
  root.value = select.value
  select.addEventListener("change", () => { root.value = select.value; root.dispatchEvent(new CustomEvent("input")) })
</script></label>""",
    )
end

struct AIButton
    label::String
end
"""
    ai_button(label)

A button whose value is the number of times it was clicked (`0` before the first click):
`@bind ai_more_1 ai_button("Ask another model")`.
"""
ai_button(label) = AIButton(String(label))
Base.get(::AIButton) = 0

function Base.show(io::IO, ::MIME"text/html", w::AIButton)
    return print(
        io,
        """<span class="paif-button"><button type="button">$(html_escape(w.label))</button><script>
  const root = currentScript.parentElement
  let clicks = 0
  root.value = 0
  root.querySelector("button").addEventListener("click", () => { clicks += 1; root.value = clicks; root.dispatchEvent(new CustomEvent("input")) })
</script></span>""",
    )
end

"""
    ai_second_opinion_button(paif_cfg; label = "Ask another model")

The button for `@ai_hint(...; second_opinion = ai_more_1)`; nothing is shown when only one model is listed or none is available
(the value then stays `missing`, which asks for no second opinion).
"""
function ai_second_opinion_button(cfg::AIFeedbackConfig; label="Ask another model")
    show_button = length(model_options(cfg)) > 1 && ai_features_shown(cfg)
    return show_button ? AIButton(String(label)) : Base.Docs.HTML("")
end
