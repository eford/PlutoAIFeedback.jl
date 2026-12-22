// Private: lives only in the Worker. Keep this folder out of any public repo.
// Key = exercise id the notebook sends. One entry per response_* cell.
export const EXERCISES = {
  "ex1-1a": {
    question: "PASTE THE QUESTION TEXT FROM THE NOTEBOOK",
    reference: "PASTE YOUR SOLUTION TEXT FROM THE response_1a CELL",
    notes: "Optional: common mistakes, what a good answer must mention.",
    // Optional per-exercise overrides of the defaults in wrangler.toml:
    // maxWords: 60,
    // maxTokens: 300,
  },
};
