"""
    PlutoAIFeedback

AI hints on free-text answers in Pluto notebooks. Instructors keep the questions, reference
answers and prompts in an encrypted data file; notebooks call [`@ai_hint`](@ref) under each
answer cell. Hints are cached on disk next to the notebook.

See the documentation for the student-side and instructor-side workflows.
"""
module PlutoAIFeedback

using Base64: base64decode, base64encode
using Downloads: Downloads
using HTTP: HTTP
using JSON: JSON
using Markdown: Markdown
using PlutoLinks: PlutoLinks
using SHA: hmac_sha256, sha256
using TOML: TOML

# Student and instructor API. The grading assistant lives in the submodule `PlutoAIFeedback.Grading` (`using PlutoAIFeedback.Grading`).
export AIFeedbackConfig,
    @ai_hint, @ai_code_hint, AIHint, ai_summary, ai_log, model_options, default_model
export ai_features_shown
export ai_checkbox, ai_model_picker, ai_button, ai_second_opinion_button
export @explain_error,
    ai_error_button, ai_error_sent, ai_error_reset_button, ai_error_reset
export ai_feedback_widget,
    ai_feedback_export, ai_ratings_summary, ai_ratings_load, feedback_settings
export build_data,
    validate_exercises,
    check_setup,
    check_notebook,
    notebook_hint_ids,
    new_exercises_template
export request_hint, request_result
export ollama_available
export MockServer

include("crypto.jl")
include("jsonl.jl")
include("result.jl")
include("config.jl")
include("ollama.jl")
include("stats.jl")
include("cache.jl")
include("backends.jl")
include("prompts.jl")
include("code.jl")
include("pipeline.jl")
include("widgets.jl")
include("feedback.jl")
include("collect.jl")
include("hint.jl")
include("explain.jl")
include("instructor.jl")
include("mock.jl")
include("grading.jl")

end # module
