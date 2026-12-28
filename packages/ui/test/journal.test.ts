import { describe, expect, test } from "bun:test";
import { applyJournalFigure } from "@rsage/shared";

const doc = [
  "```{r}",
  "#| label: setup",
  "library(ggplot2)",
  "```",
  "",
  "```{r}",
  "#| label: fig-a",
  "#| fig-width: 7",
  "d <- head(mtcars)",
  "ggplot(d, aes(wt, mpg)) +",
  "  geom_point()",
  "```",
].join("\n");

const run = "d <- head(mtcars)\nggplot(d, aes(wt, mpg)) +\n  geom_point()";
const code = "fig <- ggplot(d, aes(wt, mpg)) +\n  geom_point()\nfig <- fig +\n  theme_bw(base_size = 7)\nfig";

describe("applyJournalFigure", () => {
  test("replaces the figure, sets the chunk size and adds no library", () => {
    const r = applyJournalFigure(doc, run, { first_line: 2, last_line: 3 }, code, { "fig-width": 3.5, "fig-height": 2.62 })!;
    const lines = r.text.split("\n");
    expect(r.addedLibrary).toBe(false);
    expect(lines.slice(5, 9)).toEqual(["```{r}", "#| label: fig-a", "#| fig-width: 3.5", "#| fig-height: 2.62"]);
    expect(lines[9]).toBe("d <- head(mtcars)");
    expect(lines[10]).toBe("fig <- ggplot(d, aes(wt, mpg)) +");
    expect(lines.at(-2)).toBe("fig");
    expect(r.text).not.toContain("library(tidyplots)");
    expect(lines[r.line - 1]).toBe("fig <- ggplot(d, aes(wt, mpg)) +");
  });

  test("returns null when the code is gone", () => {
    expect(applyJournalFigure(doc, "plot(1)", { first_line: 1, last_line: 1 }, code, {})).toBeNull();
  });
});
