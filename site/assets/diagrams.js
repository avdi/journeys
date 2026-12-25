// Renders the guide's Mermaid diagrams in the page's palette.
const palette = getComputedStyle(document.documentElement);
const colour = (name) => palette.getPropertyValue(name).trim();
const dark = matchMedia("(prefers-color-scheme: dark)");

mermaid.initialize({
  startOnLoad: false,
  theme: "base",
  themeVariables: {
    darkMode: dark.matches,
    fontFamily: colour("--serif"),
    fontSize: "15px",
    background: colour("--card"),
    primaryColor: colour("--tint"),
    primaryTextColor: colour("--ink"),
    primaryBorderColor: colour("--ink"),
    secondaryColor: colour("--card"),
    tertiaryColor: colour("--card"),
    lineColor: colour("--ink"),
    textColor: colour("--ink"),
    noteBkgColor: colour("--card"),
    noteTextColor: colour("--ink"),
    noteBorderColor: colour("--rule"),
    edgeLabelBackground: colour("--card"),
  },
});

// Mermaid measures its labels as it draws, so every face of the typeface is
// loaded first. A drawing then keeps three quarters of its natural width and
// scrolls on a narrow screen, where shrinking it to fit would leave the labels
// unreadable.
Promise.all(["", "bold ", "italic "].map((face) => document.fonts.load(`${face}15px ${colour("--serif")}`)))
  .then(() => mermaid.run({ querySelector: "pre.mermaid" }))
  .then(() => document.querySelectorAll("pre.mermaid svg").forEach((drawing) => drawing.style.setProperty("--natural-width", drawing.style.maxWidth)));

// A diagram is drawn once in fixed colours, so a change of scheme redraws the page.
dark.addEventListener("change", () => location.reload());
