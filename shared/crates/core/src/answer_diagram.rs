//! Diagrams in answers.
//!
//! A system-design answer is easier to follow with the boxes in front of you.
//! For those questions the prompt asks the model to end its answer with a small
//! Mermaid flowchart. The block is parsed and laid out here, and each app draws
//! the boxes and arrows natively: no web view, no network, the same picture on
//! macOS and Windows.
//!
//! Only the flowchart subset an architecture sketch needs is understood
//! (`flowchart LR|TD`, `A[Label] --> B[(Database)]`, `-->|label|`, chains and
//! `&`). Anything else, or a block cut off by the token budget, is dropped and
//! the prose answer stands alone; nothing is retried, so a diagram never costs
//! a second request.
//!
//! The answer pipeline (length fitting, cut-off detection, sentence
//! truncation) works on prose. `split_prose` takes the diagram off before it
//! and `with_prose` puts it back after, so the block is never counted as
//! words, trimmed mid-line, or mistaken for an unfinished sentence.

use std::collections::HashMap;

use crate::models::{QuestionCategory, UtteranceIntent};
use crate::response_quality::ResponseBand;

/// Output tokens a diagram may add to the live budget.
pub const DIAGRAM_TOKEN_ALLOWANCE: u32 = 200;
const MAX_NODES: usize = 14;
const MAX_EDGES: usize = 24;
const MAX_LABEL_CHARS: usize = 28;
const NODE_HEIGHT: f64 = 36.0;
const LAYER_GAP: f64 = 56.0;
const NODE_GAP: f64 = 22.0;
/// About the width an answer panel gives a diagram, in points.
const PANEL_WIDTH: f64 = 380.0;

const FENCE_OPEN: &str = "```mermaid";
const FENCE_CLOSE: &str = "```";

/// The instruction added to the prompt when [`turn_wants_diagram`] is true.
pub const DIAGRAM_INSTRUCTION: &str = "DIAGRAM: After the spoken answer, add one Mermaid flowchart of the architecture you described, in a ```mermaid block, and nothing after it. Use `flowchart LR` (or `flowchart TD` for a hierarchy), at most 10 nodes, labels of at most 4 words, shapes A[Service], B[(Database)], C{Decision}, arrows A --> B or A -->|label| B. No subgraphs, styles, classes or other diagram types. The words of the answer must stand on their own without the diagram.";

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum DiagramShape {
    Box,
    Rounded,
    Database,
    Decision,
    Circle,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DiagramNode {
    pub id: String,
    pub label: String,
    pub shape: DiagramShape,
    /// Top-left corner and size, in points.
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct DiagramEdge {
    pub from: String,
    pub to: String,
    pub label: String,
    pub dashed: bool,
    /// Start and end of the arrow, on the two node borders, in points.
    pub start_x: f64,
    pub start_y: f64,
    pub end_x: f64,
    pub end_y: f64,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AnswerDiagram {
    pub nodes: Vec<DiagramNode>,
    pub edges: Vec<DiagramEdge>,
    pub width: f64,
    pub height: f64,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AnswerDiagramSplit {
    /// The answer without the diagram block, for the text view.
    pub prose: String,
    pub diagram: Option<AnswerDiagram>,
    /// A block has opened but not closed yet: the answer is still streaming it.
    pub drawing: bool,
}

/// Whether this turn's answer should end with a diagram.
#[uniffi::export]
pub fn turn_wants_diagram(
    text: String,
    category: QuestionCategory,
    intent: UtteranceIntent,
    band: ResponseBand,
) -> bool {
    let asks = matches!(intent, UtteranceIntent::Question | UtteranceIntent::Instruction);
    let deep = matches!(band, ResponseBand::Standard | ResponseBand::Expanded);
    let lowered = text.to_lowercase();
    let named = ["diagram", "draw ", "sketch", "whiteboard", "architecture"]
        .iter()
        .any(|word| lowered.contains(word));
    asks && match category {
        QuestionCategory::SystemDesign => deep || named,
        QuestionCategory::Technical => named && lowered.contains("design") || lowered.contains("diagram"),
        _ => false,
    }
}

/// Splits a (possibly still streaming) answer into prose and diagram.
#[uniffi::export]
pub fn split_answer_diagram(text: String) -> AnswerDiagramSplit {
    let Some(open) = find_fence(&text) else {
        // The opening fence is still arriving ("```", "```mer"): it is not
        // prose, and showing it for a chunk is a flash of raw markup.
        if let Some((at, drawing)) = partial_fence(&text) {
            return AnswerDiagramSplit { prose: text[..at].trim_end().to_string(), diagram: None, drawing };
        }
        return AnswerDiagramSplit { prose: text, diagram: None, drawing: false };
    };
    let before = text[..open].trim_end();
    let body_start = open + FENCE_OPEN.len();
    match text[body_start..].find(FENCE_CLOSE) {
        None => AnswerDiagramSplit { prose: before.to_string(), diagram: None, drawing: true },
        Some(close) => {
            let body = &text[body_start..body_start + close];
            let after = text[body_start + close + FENCE_CLOSE.len()..].trim();
            let prose = if after.is_empty() {
                before.to_string()
            } else {
                format!("{before}\n\n{after}")
            };
            AnswerDiagramSplit { prose, diagram: parse_and_layout(body), drawing: false }
        }
    }
}

/// Prose, and the closed diagram block (fence included) when there is one.
/// An unclosed block is dropped: it was cut off and cannot be drawn.
pub(crate) fn split_prose(text: &str) -> (String, Option<String>) {
    let Some(open) = find_fence(text) else {
        return (text.to_string(), None);
    };
    let body_start = open + FENCE_OPEN.len();
    let before = text[..open].trim_end();
    match text[body_start..].find(FENCE_CLOSE) {
        None => (before.to_string(), None),
        Some(close) => {
            let end = body_start + close + FENCE_CLOSE.len();
            let after = text[end..].trim();
            let prose = if after.is_empty() { before.to_string() } else { format!("{before}\n\n{after}") };
            (prose, Some(text[open..end].to_string()))
        }
    }
}

/// Runs `transform` on the prose of `text` and puts the diagram back after it.
pub(crate) fn with_prose(text: &str, transform: impl FnOnce(String) -> String) -> String {
    let (prose, block) = split_prose(text);
    let result = transform(prose);
    match block {
        Some(block) if !result.trim().is_empty() => format!("{}\n\n{block}", result.trim_end()),
        _ => result,
    }
}

/// `text` without any diagram block, e.g. for conversation history.
pub(crate) fn without_diagram(text: &str) -> String {
    if find_fence(text).is_none() {
        return text.to_string();
    }
    split_prose(text).0
}

/// Where an opening fence that has only partly arrived starts, and whether
/// enough of it ("```m" or more) has come to say a diagram is on the way.
/// Only the last line can hold one, and only a prefix of "```mermaid".
fn partial_fence(text: &str) -> Option<(usize, bool)> {
    let start = text.rfind('\n').map_or(0, |i| i + 1);
    let tail = text[start..].to_ascii_lowercase();
    (!tail.is_empty() && FENCE_OPEN.starts_with(&tail)).then_some((start, tail.len() > 3))
}

fn find_fence(text: &str) -> Option<usize> {
    text.find(FENCE_OPEN)
        .or_else(|| text.to_ascii_lowercase().find(FENCE_OPEN))
}

// MARK: - Parsing

#[derive(Clone, Copy, PartialEq)]
enum Direction {
    Down,
    Right,
}

struct ParsedEdge {
    from: usize,
    to: usize,
    label: String,
    dashed: bool,
}

#[derive(Default)]
struct Graph {
    ids: Vec<String>,
    labels: Vec<String>,
    shapes: Vec<DiagramShape>,
    index: HashMap<String, usize>,
    edges: Vec<ParsedEdge>,
}

impl Graph {
    fn node(&mut self, id: &str, label: Option<(String, DiagramShape)>) -> usize {
        let index = match self.index.get(id) {
            Some(&index) => index,
            None => {
                self.ids.push(id.to_string());
                self.labels.push(id.to_string());
                self.shapes.push(DiagramShape::Box);
                self.index.insert(id.to_string(), self.ids.len() - 1);
                self.ids.len() - 1
            }
        };
        if let Some((label, shape)) = label {
            self.labels[index] = label;
            self.shapes[index] = shape;
        }
        index
    }
}

fn parse_and_layout(body: &str) -> Option<AnswerDiagram> {
    let (direction, graph) = parse(body)?;
    if graph.ids.len() < 2 || graph.ids.len() > MAX_NODES || graph.edges.is_empty() || graph.edges.len() > MAX_EDGES {
        return None;
    }
    // The answer panel is narrow. A wide left-to-right chart is scaled down
    // until its labels cannot be read, so take whichever direction keeps the
    // larger scale at that width (the one the model asked for on a tie).
    let asked = layout(direction, &graph);
    let other = layout(if direction == Direction::Down { Direction::Right } else { Direction::Down }, &graph);
    let scale = |d: &AnswerDiagram| (PANEL_WIDTH / d.width).min(1.0);
    Some(if scale(&other) > scale(&asked) + 0.05 { other } else { asked })
}

fn parse(body: &str) -> Option<(Direction, Graph)> {
    let mut lines = body
        .lines()
        .flat_map(|line| line.split(';'))
        .map(str::trim)
        .filter(|line| !line.is_empty() && !line.starts_with("%%"));
    let header = lines.next()?.to_ascii_lowercase();
    let mut words = header.split_whitespace();
    if !matches!(words.next(), Some("flowchart" | "graph")) {
        return None;
    }
    let direction = match words.next() {
        Some("lr" | "rl") => Direction::Right,
        _ => Direction::Down,
    };
    let mut graph = Graph::default();
    for line in lines {
        let keyword = line.split_whitespace().next().unwrap_or("").to_ascii_lowercase();
        if matches!(keyword.as_str(), "subgraph" | "end" | "style" | "classdef" | "class" | "click" | "linkstyle" | "direction") {
            continue;
        }
        parse_statement(line, &mut graph)?;
    }
    Some((direction, graph))
}

/// `A[x] --> B & C -->|y| D`: groups of nodes joined by arrows.
fn parse_statement(line: &str, graph: &mut Graph) -> Option<()> {
    let mut rest = line;
    // The group before the last arrow, with that arrow's label and style.
    let mut previous: Option<(Vec<usize>, String, bool)> = None;
    loop {
        let (group_text, arrow) = next_arrow(rest);
        let group: Vec<usize> = group_text
            .split('&')
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(|node| parse_node(node).map(|(id, label)| graph.node(&id, label)))
            .collect::<Option<_>>()?;
        if group.is_empty() {
            return None;
        }
        if let Some((sources, label, dashed)) = previous.take() {
            for &from in &sources {
                for &to in &group {
                    graph.edges.push(ParsedEdge { from, to, label: label.clone(), dashed });
                }
            }
        }
        match arrow {
            None => return Some(()),
            Some((label, dashed, after)) => {
                previous = Some((group, label, dashed));
                rest = after;
            }
        }
    }
}

/// The text before the next arrow, and the arrow's label, dash style and the
/// text after it.
fn next_arrow(text: &str) -> (&str, Option<(String, bool, &str)>) {
    let bytes = text.as_bytes();
    let mut depth = 0i32;
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'[' | b'(' | b'{' => depth += 1,
            b']' | b')' | b'}' => depth -= 1,
            b'"' => {
                if let Some(close) = text[i + 1..].find('"') {
                    i += close + 1;
                }
            }
            b'-' | b'=' | b'.' if depth <= 0 => {
                if let Some((len, dashed)) = arrow_at(&text[i..]) {
                    let head = &text[..i];
                    let mut after = &text[i + len..];
                    let mut label = String::new();
                    if let Some(stripped) = after.trim_start().strip_prefix('|') {
                        if let Some(end) = stripped.find('|') {
                            label = stripped[..end].trim().trim_matches('"').to_string();
                            after = &stripped[end + 1..];
                        }
                    }
                    return (head, Some((label, dashed, after)));
                }
                // `A -- label --> B`
                if text[i..].starts_with("--") && !text[i..].starts_with("-->") {
                    if let Some(end) = text[i + 2..].find("-->") {
                        let label = text[i + 2..i + 2 + end].trim().trim_matches('"').to_string();
                        return (&text[..i], Some((label, false, &text[i + 2 + end + 3..])));
                    }
                }
            }
            _ => {}
        }
        i += 1;
    }
    (text, None)
}

/// Length and dash style of an arrow starting at `text`.
fn arrow_at(text: &str) -> Option<(usize, bool)> {
    for (arrow, dashed) in [("-.->", true), ("-.-", true), ("==>", false), ("--->", false), ("-->", false), ("---", false)] {
        if text.starts_with(arrow) {
            return Some((arrow.len(), dashed));
        }
    }
    None
}

/// `id`, `id[label]`, `id[(db)]`, `id{decision}`, `id((circle))`, `id(rounded)`.
fn parse_node(text: &str) -> Option<(String, Option<(String, DiagramShape)>)> {
    let text = text.trim();
    let id_end = text.find(['[', '(', '{']).unwrap_or(text.len());
    let id = text[..id_end].trim();
    if id.is_empty() || !id.chars().all(|c| c.is_alphanumeric() || c == '_' || c == '-') {
        return None;
    }
    let shape_text = text[id_end..].trim();
    if shape_text.is_empty() {
        return Some((id.to_string(), None));
    }
    let (shape, inner) = [
        ("[(", ")]", DiagramShape::Database),
        ("((", "))", DiagramShape::Circle),
        ("([", "])", DiagramShape::Rounded),
        ("[", "]", DiagramShape::Box),
        ("(", ")", DiagramShape::Rounded),
        ("{", "}", DiagramShape::Decision),
    ]
    .iter()
    .find_map(|(open, close, shape)| {
        shape_text.strip_prefix(open)?.strip_suffix(close).map(|inner| (*shape, inner))
    })?;
    Some((id.to_string(), Some((clean_label(inner), shape))))
}

fn clean_label(text: &str) -> String {
    let label = text
        .trim()
        .trim_matches('"')
        .replace("<br>", " ")
        .replace("<br/>", " ")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if label.chars().count() <= MAX_LABEL_CHARS {
        label
    } else {
        format!("{}…", label.chars().take(MAX_LABEL_CHARS - 1).collect::<String>().trim_end())
    }
}

// MARK: - Layout

/// Layered layout: each node sits one layer after its furthest predecessor
/// (back edges of a cycle are ignored for this), nodes in a layer are ordered
/// by the average position of their neighbours, and every layer is centred.
fn layout(direction: Direction, graph: &Graph) -> AnswerDiagram {
    let n = graph.ids.len();
    let forward = forward_edges(graph);
    let mut layer = vec![0usize; n];
    for _ in 0..n {
        let mut changed = false;
        for &(from, to) in &forward {
            if layer[to] < layer[from] + 1 {
                layer[to] = layer[from] + 1;
                changed = true;
            }
        }
        if !changed {
            break;
        }
    }
    let layer_count = layer.iter().max().map_or(1, |m| m + 1);
    let mut layers: Vec<Vec<usize>> = vec![Vec::new(); layer_count];
    for node in 0..n {
        layers[layer[node]].push(node);
    }
    order_layers(&mut layers, &forward, n);

    let sizes: Vec<(f64, f64)> = (0..n)
        .map(|i| {
            let chars = graph.labels[i].chars().count() as f64;
            let width = (chars * 7.0 + 28.0).clamp(72.0, 200.0);
            let height = match graph.shapes[i] {
                DiagramShape::Decision => NODE_HEIGHT + 12.0,
                DiagramShape::Database => NODE_HEIGHT + 8.0,
                _ => NODE_HEIGHT,
            };
            (width, height)
        })
        .collect();

    // Along: the axis the arrows mostly follow. Across: the axis a layer spreads on.
    let along_size = |i: usize| if direction == Direction::Down { sizes[i].1 } else { sizes[i].0 };
    let across_size = |i: usize| if direction == Direction::Down { sizes[i].0 } else { sizes[i].1 };
    let layer_depth: Vec<f64> = layers
        .iter()
        .map(|nodes| nodes.iter().map(|&i| along_size(i)).fold(0.0, f64::max))
        .collect();
    let layer_span: Vec<f64> = layers
        .iter()
        .map(|nodes| nodes.iter().map(|&i| across_size(i)).sum::<f64>() + NODE_GAP * nodes.len().saturating_sub(1) as f64)
        .collect();
    let span = layer_span.iter().cloned().fold(0.0, f64::max);

    let mut position = vec![(0.0, 0.0); n];
    let mut along = 0.0;
    for (index, nodes) in layers.iter().enumerate() {
        let mut across = (span - layer_span[index]) / 2.0;
        for &node in nodes {
            let centred_along = along + (layer_depth[index] - along_size(node)) / 2.0;
            position[node] = if direction == Direction::Down {
                (across, centred_along)
            } else {
                (centred_along, across)
            };
            across += across_size(node) + NODE_GAP;
        }
        along += layer_depth[index] + LAYER_GAP;
    }
    let total_along = along - LAYER_GAP;

    let nodes: Vec<DiagramNode> = (0..n)
        .map(|i| DiagramNode {
            id: graph.ids[i].clone(),
            label: graph.labels[i].clone(),
            shape: graph.shapes[i],
            x: position[i].0,
            y: position[i].1,
            width: sizes[i].0,
            height: sizes[i].1,
        })
        .collect();
    let edges = graph
        .edges
        .iter()
        .map(|edge| {
            let (start, end) = connect(&nodes[edge.from], &nodes[edge.to]);
            DiagramEdge {
                from: graph.ids[edge.from].clone(),
                to: graph.ids[edge.to].clone(),
                label: clean_label(&edge.label),
                dashed: edge.dashed,
                start_x: start.0,
                start_y: start.1,
                end_x: end.0,
                end_y: end.1,
            }
        })
        .collect();
    let (width, height) = if direction == Direction::Down { (span, total_along) } else { (total_along, span) };
    AnswerDiagram { nodes, edges, width, height }
}

/// Edges with cycle-closing ones left out, found by depth-first search from
/// the nodes in the order they were written.
fn forward_edges(graph: &Graph) -> Vec<(usize, usize)> {
    let n = graph.ids.len();
    let mut out: Vec<Vec<usize>> = vec![Vec::new(); n];
    for edge in &graph.edges {
        if edge.from != edge.to {
            out[edge.from].push(edge.to);
        }
    }
    // 0 = unseen, 1 = on the current path, 2 = done.
    let mut state = vec![0u8; n];
    let mut forward = Vec::new();
    for root in 0..n {
        if state[root] != 0 {
            continue;
        }
        let mut stack = vec![(root, 0usize)];
        state[root] = 1;
        while let Some(&mut (node, ref mut next)) = stack.last_mut() {
            if let Some(&target) = out[node].get(*next) {
                *next += 1;
                match state[target] {
                    0 => {
                        forward.push((node, target));
                        state[target] = 1;
                        stack.push((target, 0));
                    }
                    2 => forward.push((node, target)),
                    _ => {}
                }
            } else {
                state[node] = 2;
                stack.pop();
            }
        }
    }
    forward
}

fn order_layers(layers: &mut [Vec<usize>], forward: &[(usize, usize)], n: usize) {
    let mut slot = vec![0.0; n];
    let refresh = |layers: &[Vec<usize>], slot: &mut Vec<f64>| {
        for nodes in layers {
            for (position, &node) in nodes.iter().enumerate() {
                slot[node] = position as f64;
            }
        }
    };
    refresh(layers, &mut slot);
    for pass in 0..4 {
        let downward = pass % 2 == 0;
        for index in 0..layers.len() {
            let index = if downward { index } else { layers.len() - 1 - index };
            let mut keyed: Vec<(f64, usize)> = layers[index]
                .iter()
                .map(|&node| {
                    let neighbours: Vec<f64> = forward
                        .iter()
                        .filter_map(|&(from, to)| {
                            if downward && to == node { Some(slot[from]) }
                            else if !downward && from == node { Some(slot[to]) }
                            else { None }
                        })
                        .collect();
                    let key = if neighbours.is_empty() {
                        slot[node]
                    } else {
                        neighbours.iter().sum::<f64>() / neighbours.len() as f64
                    };
                    (key, node)
                })
                .collect();
            keyed.sort_by(|a, b| a.0.partial_cmp(&b.0).unwrap_or(std::cmp::Ordering::Equal));
            layers[index] = keyed.into_iter().map(|(_, node)| node).collect();
            refresh(layers, &mut slot);
        }
    }
}

/// Where an arrow from `a` to `b` leaves and enters: the point on each node's
/// border along the line between their centres.
fn connect(a: &DiagramNode, b: &DiagramNode) -> ((f64, f64), (f64, f64)) {
    let centre = |node: &DiagramNode| (node.x + node.width / 2.0, node.y + node.height / 2.0);
    let (ac, bc) = (centre(a), centre(b));
    let border = |node: &DiagramNode, from: (f64, f64), toward: (f64, f64)| {
        let (dx, dy) = (toward.0 - from.0, toward.1 - from.1);
        if dx == 0.0 && dy == 0.0 {
            return from;
        }
        let sx = if dx == 0.0 { f64::INFINITY } else { (node.width / 2.0) / dx.abs() };
        let sy = if dy == 0.0 { f64::INFINITY } else { (node.height / 2.0) / dy.abs() };
        let s = sx.min(sy);
        (from.0 + dx * s, from.1 + dy * s)
    };
    (border(a, ac, bc), border(b, bc, ac))
}

#[cfg(test)]
mod tests {
    use super::*;

    const ANSWER: &str = "I'd put an API gateway in front of the services.\n\n```mermaid\nflowchart LR\n  C[Client] --> G[API Gateway]\n  G -->|writes| O[Order Service]\n  G --> P[Payment Service]\n  O --> DB[(Postgres)]\n  P -.-> Q[Kafka]\n```";

    #[test]
    fn a_finished_block_becomes_a_laid_out_diagram() {
        let split = split_answer_diagram(ANSWER.to_string());
        assert_eq!(split.prose, "I'd put an API gateway in front of the services.");
        assert!(!split.drawing);
        let diagram = split.diagram.expect("diagram");
        assert_eq!(diagram.nodes.len(), 6);
        assert_eq!(diagram.edges.len(), 5);
        let node = |id: &str| diagram.nodes.iter().find(|n| n.id == id).unwrap();
        assert_eq!(node("DB").shape, DiagramShape::Database);
        assert_eq!(node("G").label, "API Gateway");
        // Four layers do not fit the panel side by side, so they stack: every
        // arrow moves down.
        assert!(node("C").y < node("G").y && node("G").y < node("O").y && node("O").y < node("DB").y);
        let labelled = diagram.edges.iter().find(|e| e.label == "writes").unwrap();
        assert_eq!((labelled.from.as_str(), labelled.to.as_str()), ("G", "O"));
        assert!(diagram.edges.iter().any(|e| e.dashed));
        // Nothing overlaps and everything fits the canvas.
        for a in &diagram.nodes {
            assert!(a.x >= 0.0 && a.y >= 0.0 && a.x + a.width <= diagram.width + 0.01 && a.y + a.height <= diagram.height + 0.01);
            for b in &diagram.nodes {
                if a.id != b.id {
                    let apart = a.x + a.width <= b.x || b.x + b.width <= a.x || a.y + a.height <= b.y || b.y + b.height <= a.y;
                    assert!(apart, "{} overlaps {}", a.id, b.id);
                }
            }
        }
    }

    #[test]
    fn a_streaming_block_is_hidden_until_it_closes() {
        let partial = &ANSWER[..ANSWER.find("O -->").unwrap()];
        let split = split_answer_diagram(partial.to_string());
        assert!(split.drawing);
        assert!(split.diagram.is_none());
        assert_eq!(split.prose, "I'd put an API gateway in front of the services.");
        let plain = split_answer_diagram("No diagram here.".into());
        assert_eq!(plain.prose, "No diagram here.");
        assert!(!plain.drawing && plain.diagram.is_none());
    }

    #[test]
    fn a_half_arrived_opening_fence_never_shows_as_prose() {
        let lead = "I'd put an API gateway in front of the services.";
        for opener in ["`", "``", "```", "```m", "```mer", "```mermai", "```MERM"] {
            let split = split_answer_diagram(format!("{lead}\n\n{opener}"));
            assert_eq!(split.prose, lead, "{opener}");
            assert_eq!(split.drawing, opener.len() > 3, "{opener}");
            assert!(split.diagram.is_none());
        }
        // Other code blocks and ordinary backticks are prose.
        for text in ["Use ```python", "Run `ls` first.", "Two `` ticks", "```json"] {
            let split = split_answer_diagram(text.to_string());
            assert_eq!(split.prose, text);
            assert!(!split.drawing);
        }
    }

    #[test]
    fn top_down_chains_ampersands_and_cycles_lay_out() {
        let split = split_answer_diagram("x\n```mermaid\ngraph TD\nA[Users] --> B[LB] --> C[Web 1] & D[Web 2]\nC --> E[(Cache)]\nD --> E\nE --> A\n```".into());
        let diagram = split.diagram.expect("diagram");
        let node = |id: &str| diagram.nodes.iter().find(|n| n.id == id).unwrap().clone();
        assert!(node("A").y < node("B").y && node("B").y < node("C").y && node("C").y < node("E").y);
        assert_eq!(node("C").y, node("D").y, "siblings share a layer");
        assert_eq!(diagram.edges.len(), 6);
    }

    #[test]
    fn unsupported_or_oversized_blocks_are_dropped_not_retried() {
        let sequence = split_answer_diagram("Text.\n```mermaid\nsequenceDiagram\nA->>B: hi\n```".into());
        assert_eq!(sequence.prose, "Text.");
        assert!(sequence.diagram.is_none() && !sequence.drawing);
        let many = (0..20).map(|i| format!("N{i} --> N{}", i + 1)).collect::<Vec<_>>().join("\n");
        assert!(split_answer_diagram(format!("t\n```mermaid\nflowchart LR\n{many}\n```")).diagram.is_none());
        assert!(split_answer_diagram("t\n```mermaid\nflowchart LR\nA[One]\n```".into()).diagram.is_none());
    }

    #[test]
    fn the_pipeline_works_on_prose_and_keeps_the_block() {
        let shouted = with_prose(ANSWER, |prose| prose.to_uppercase());
        assert!(shouted.starts_with("I'D PUT AN API GATEWAY"));
        assert!(shouted.ends_with("P -.-> Q[Kafka]\n```"));
        // A block the budget cut off is dropped.
        let cut = &ANSWER[..ANSWER.len() - 20];
        assert_eq!(with_prose(cut, |p| p), "I'd put an API gateway in front of the services.");
        assert_eq!(without_diagram(ANSWER), "I'd put an API gateway in front of the services.");
    }

    #[test]
    fn only_design_questions_ask_for_a_diagram() {
        let wants = |text: &str, category, band| {
            turn_wants_diagram(text.into(), category, UtteranceIntent::Question, band)
        };
        assert!(wants("How would you design a URL shortener?", QuestionCategory::SystemDesign, ResponseBand::Standard));
        assert!(!wants("Is Redis single-threaded?", QuestionCategory::SystemDesign, ResponseBand::Short));
        assert!(wants("Can you draw the architecture?", QuestionCategory::SystemDesign, ResponseBand::Short));
        assert!(!wants("Tell me about yourself", QuestionCategory::Behavioral, ResponseBand::Expanded));
        assert!(!turn_wants_diagram("Design it".into(), QuestionCategory::SystemDesign,
            UtteranceIntent::Acknowledgement, ResponseBand::Expanded));
    }

    #[test]
    fn a_short_chain_keeps_the_direction_it_was_written_in() {
        let d = split_answer_diagram("t\n```mermaid\nflowchart LR\nA[App] --> B[(DB)]\n```".into()).diagram.unwrap();
        let centre_y = |n: &DiagramNode| n.y + n.height / 2.0;
        assert!(d.nodes[0].x < d.nodes[1].x && centre_y(&d.nodes[0]) == centre_y(&d.nodes[1]));
        assert!(d.width <= PANEL_WIDTH);
    }

    #[test]
    fn labels_are_tidied() {
        let split = split_answer_diagram("t\n```mermaid\nflowchart LR\nA[\"Very long label for a service that goes on and on\"] --> B(Queue<br>worker)\nA -- reads --> C{OK?}\n```".into());
        let d = split.diagram.unwrap();
        let a = d.nodes.iter().find(|n| n.id == "A").unwrap();
        assert!(a.label.ends_with('…') && a.label.chars().count() <= MAX_LABEL_CHARS);
        assert_eq!(d.nodes.iter().find(|n| n.id == "B").unwrap().label, "Queue worker");
        assert_eq!(d.nodes.iter().find(|n| n.id == "C").unwrap().shape, DiagramShape::Decision);
        assert!(d.edges.iter().any(|e| e.label == "reads"));
    }
}
