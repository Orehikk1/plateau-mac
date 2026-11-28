// Plateau books: shared style. Teenage Engineering field-guide look:
// warm grey paper, black ink, one orange, Space Grotesk + mono.

#let paper = rgb("#ECEAE5")
#let ink = rgb("#141516")
#let mute = rgb("#7D7C77")
#let line-c = rgb("#C9C6BF")
#let orange = rgb("#FF5F1F")
#let card = rgb("#F7F6F3")
#let disp = rgb("#0E0F10")

#let pad2(n) = if n < 10 { "0" + str(n) } else { str(n) }
#let mono(body) = text(font: "Menlo", size: 0.86em, body)

#let book(title: "", kind: "", body) = {
  set document(title: title, author: "Plateau")
  set page(
    width: 170mm, height: 240mm,
    margin: (x: 16mm, top: 18mm, bottom: 20mm),
    fill: paper,
    header: context {
      if counter(page).get().first() > 1 [
        #set text(font: "Menlo", size: 6.5pt, fill: mute, tracking: 1.2pt)
        #grid(columns: (1fr, auto), upper("Plateau · " + kind), upper(title))
        #v(-4pt)
        #line(length: 100%, stroke: 0.4pt + line-c)
      ]
    },
    footer: context {
      if counter(page).get().first() > 1 [
        #set text(font: "Menlo", size: 7pt, fill: mute)
        #grid(columns: (1fr, auto),
          [], box(fill: ink, inset: (x: 5pt, y: 3pt), radius: 2pt,
            text(fill: paper, weight: "bold", pad2(counter(page).get().first()))))
      ]
    },
  )
  set text(font: "Space Grotesk", size: 9.6pt, fill: ink, weight: "medium", lang: "en")
  set par(leading: 0.62em, justify: false)
  set heading(numbering: (..n) => pad2(n.pos().first()))
  show heading.where(level: 1): it => block(sticky: true, below: 0pt)[
    #v(7mm, weak: true)
    #grid(columns: (auto, 1fr), column-gutter: 8pt,
      box(fill: orange, inset: (x: 6pt, y: 4pt), radius: 2pt,
        text(font: "Menlo", size: 9pt, weight: "bold", fill: ink, counter(heading).display())),
      align(horizon, line(length: 100%, stroke: 0.6pt + ink)))
    #v(3mm)
    #text(size: 19pt, weight: "bold", tracking: -0.4pt, it.body)
    #v(2.5mm)
  ]
  show heading.where(level: 2): it => block(sticky: true, above: 4mm, below: 2mm,
    text(font: "Menlo", size: 7.5pt, weight: "bold", tracking: 1.4pt, fill: mute, upper(it.body)))
  show raw: set text(font: "Menlo", size: 7.2pt)
  show raw.where(block: true): it => block(fill: disp, inset: 9pt, radius: 5pt, width: 100%, breakable: false,
    text(fill: rgb("#F2F1ED"), it))
  set table(stroke: (x, y) => (bottom: 0.4pt + line-c), inset: (x: 4pt, y: 4.5pt))
  show table.cell.where(y: 0): set text(font: "Menlo", size: 6.8pt, weight: "bold", fill: mute)
  show table: set text(size: 8.4pt)
  show table: it => block(breakable: false, it)
  body
}

#let cover(title: "", sub: "", kind: "", note: "") = page(fill: disp, margin: 16mm, header: none, footer: none)[
  #set text(font: "Space Grotesk", weight: "medium", fill: rgb("#F2F1ED"))
  #grid(columns: (1fr, auto),
    text(font: "Menlo", size: 7pt, tracking: 2pt, fill: rgb("#8A8B8C"), upper(kind)),
    text(font: "Menlo", size: 7pt, tracking: 2pt, fill: rgb("#8A8B8C"), "2026 · V2.1"))
  #v(18mm)
  #image("assets/icon.png", width: 46mm)
  #v(12mm)
  #text(size: 46pt, weight: "bold", tracking: -1.5pt, title)
  #v(-6mm)
  #text(size: 15pt, fill: rgb("#B5B6B7"), sub)
  #v(1fr)
  #box(fill: orange, inset: (x: 8pt, y: 6pt), radius: 3pt,
    text(font: "Menlo", size: 8pt, weight: "bold", fill: ink, tracking: 1.4pt, upper(note)))
  #v(6mm)
  #text(font: "Menlo", size: 6.8pt, fill: rgb("#8A8B8C"))[Segway PT battery tester for the Pukshofer SL02 charger and SS01 load · macOS · built with Claude]
]

// Orange sticker for warnings.
#let warn(body) = block(fill: orange, inset: 9pt, radius: 4pt, width: 100%,
  text(fill: ink, weight: "bold", body))

// Grey card for tips.
#let tip(title, body) = block(fill: card, stroke: 0.4pt + line-c, inset: 9pt, radius: 5pt, width: 100%)[
  #text(font: "Menlo", size: 6.8pt, weight: "bold", tracking: 1.2pt, fill: mute, upper(title))
  #v(-1mm)
  #body
]

// A big number with a label, like the instrument display.
#let readout(value, label) = box(fill: disp, inset: (x: 10pt, y: 8pt), radius: 5pt)[
  #text(font: "Menlo", size: 6.5pt, fill: rgb("#8A8B8C"), tracking: 1.2pt, upper(label)) \
  #text(size: 20pt, weight: "bold", fill: rgb("#F2F1ED"), value)
]

#let fig(path, caption, width: 100%) = figure(
  block(radius: 6pt, clip: true, stroke: 0.4pt + line-c, image(path, width: width)),
  caption: text(font: "Menlo", size: 7pt, fill: mute, caption),
)

#let key(name) = box(fill: card, stroke: 0.5pt + ink, inset: (x: 4pt, y: 1.5pt), radius: 2.5pt,
  baseline: 2pt, text(font: "Menlo", size: 7.5pt, weight: "bold", name))


// Our own signal-flow diagram: a row of steps joined by arrows.
#let flow(..steps) = {
  let items = steps.pos()
  let cells = ()
  for (i, it) in items.enumerate() {
    let (title, sub) = if type(it) == array { (it.at(0), it.at(1)) } else { (it, "") }
    let last = i == items.len() - 1
    cells.push(box(fill: if last { orange } else { card }, stroke: 0.6pt + ink, radius: 4pt, inset: (x: 6pt, y: 5pt))[
      #text(font: "Menlo", size: 7.5pt, weight: "bold", title)
      #if sub != "" [ \ #text(font: "Menlo", size: 6pt, fill: if last { ink } else { mute }, sub)]
    ])
    if not last { cells.push(align(horizon, text(font: "Menlo", size: 10pt, fill: mute, "→"))) }
  }
  block(width: 100%, inset: (y: 3pt), grid(columns: cells.len(), column-gutter: 4pt, align: horizon, ..cells))
}
