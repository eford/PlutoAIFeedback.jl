using Documenter
using PlutoAIFeedback

DocMeta.setdocmeta!(
    PlutoAIFeedback, :DocTestSetup, :(using PlutoAIFeedback); recursive=true
)

makedocs(;
    modules=[PlutoAIFeedback, PlutoAIFeedback.Grading],
    sitename="PlutoAIFeedback.jl",
    authors="Eric Ford",
    remotes=Dict(
        dirname(@__DIR__) => Documenter.Remotes.GitHub("eford", "PlutoAIFeedback.jl")
    ),
    format=Documenter.HTML(;
        prettyurls=get(ENV, "CI", nothing) == "true",
        repolink="https://github.com/eford/PlutoAIFeedback.jl",
        edit_link="main",
        size_threshold_warn=200 * 1024,
    ),
    pages=[
        "Home" => "index.md",
        "Student guide" => "student.md",
        "Instructor guide" => "instructor.md",
        "Grading assistant" => "grading.md",
        "API reference" => "api.md",
        "Troubleshooting and development" => "development.md",
    ],
    warnonly=[:missing_docs],
)

deploydocs(; repo="github.com/eford/PlutoAIFeedback.jl", devbranch="main")
