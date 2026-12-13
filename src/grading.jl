"""
    PlutoAIFeedback.Grading

The instructor's grading assistant: read students' Pluto notebooks (statically, or by running them in throwaway copies),
grade rubric and code exercises with per-item evidence, and write an HTML report plus CSV gradebooks. Not loaded into the
namespace by `using PlutoAIFeedback`; use `using PlutoAIFeedback.Grading`. The command-line front end is `bin/paif-grade.jl`.

Nothing is sent to a model without `yes = true`, student clones are never modified, and run-mode results are advisory
(see [`read_collected`](@ref)).
"""
module Grading

using JSON: JSON
using Markdown: Markdown
using SHA: hmac_sha256, sha256

# internals of the parent module that the grader builds on
import ..PlutoAIFeedback:
    AIFeedbackConfig,
    CodePayload,
    PROMPT_HASH,
    CRITIQUE_PROMPT,
    call_model,
    code_prompts,
    data_version,
    default_model,
    model_alias,
    exercise_tokens,
    exercise_words,
    extract_json,
    feedback_call,
    grade_fields,
    grading_evidence_prompt,
    neutralize,
    normalize_classification,
    rubric_items,
    run_cases,
    user_prompt,
    with_truncation,
    ai_decode,
    ai_ratings_load,
    build_data,
    validate_exercises,
    coerce_rating,
    comment_text,
    split_macro_args,
    append_jsonl,
    read_appended,
    record_signature

export grading_config, plan_class, grade_class, describe, write_report, student_reactions
export GradeResult, GradeInput, grade_input, grading_model, critique_hint, GradeCache
export Submission, extract_submissions, find_notebooks, find_students
export read_collected, load_collected, collected_file, collected_at

include("grading_collect.jl")
include("grading_extract.jl")
include("grading_engine.jl")
include("grading_class.jl")
include("grading_report.jl")

end # module Grading
