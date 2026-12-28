import { describe, expect, test } from "bun:test";
import { FIGURE_GUIDE, FIGURE_GUIDE_TOPICS, figureGuide } from "../src/assistant/figure-guide";
import { TOOL_SPECS } from "../src/assistant/tools";

describe("figure guide", () => {
  test("every topic is short, R-only and offered by the tool", () => {
    const spec = TOOL_SPECS.find((t) => t.name === "get_figure_guide")!;
    expect((spec.parameters as any).properties.topic.enum).toEqual([...FIGURE_GUIDE_TOPICS]);
    for (const t of FIGURE_GUIDE_TOPICS) {
      const g = FIGURE_GUIDE[t];
      expect(g.length).toBeLessThan(5000);
      expect(g).not.toMatch(/matplotlib|pypubfigs|\bpython\b/i);
      expect(figureGuide(t)).toBe(g);
    }
  });

  test("an unknown topic lists the topics", () => {
    expect(figureGuide("nope")).toContain("Topics: review, improve");
  });
});
