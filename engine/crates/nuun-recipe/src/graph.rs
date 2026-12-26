//! A flow as nodes and connections (docs/features/flow-editor.md, F3), and the rules a person cannot break by
//! connecting. The presets keep their `stages`; a variant may bring its own graph. The app draws what this module
//! answers: which connections fit, where a node can go and how a problem is solved. It never decides them.
//!
//! What the planner obeys is what a graph can say: the backup gets everything, a filter by type rules only the copy
//! for editing, and the source is cleaned after every copy.

use crate::flows::text;
use nu9ve_json::{Error, Result};
use serde_json::{Map, Value, json};
use std::collections::BTreeSet;

/// The filter by type: the only node no preset has.
pub const TYPE: &str = "type";
const MAX_NODES: usize = 40;
const MAX_EDGES: usize = 200;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Graph {
    pub nodes: Vec<String>,
    pub edges: Vec<(String, String)>,
}

impl Graph {
    /// Each stage of a declared flow goes to everything in the next one.
    pub fn of(flow: &Value) -> Graph {
        let stages: Vec<Vec<String>> = flow["stages"]
            .as_array()
            .into_iter()
            .flatten()
            .map(|s| {
                s.as_array()
                    .into_iter()
                    .flatten()
                    .map(|b| text(b, "id").to_owned())
                    .collect()
            })
            .collect();
        let mut edges = Vec::new();
        for pair in stages.windows(2) {
            for from in &pair[0] {
                for to in &pair[1] {
                    edges.push((from.clone(), to.clone()));
                }
            }
        }
        Graph {
            nodes: stages.concat(),
            edges,
        }
    }

    /// `{"nodes": [id], "edges": [[from, to]]}`, with every edge between two different nodes of it, once.
    pub fn parse(value: &Value) -> Option<Graph> {
        let (nodes, edges) = (value["nodes"].as_array()?, value["edges"].as_array()?);
        if nodes.len() > MAX_NODES || edges.len() > MAX_EDGES {
            return None;
        }
        let nodes: Vec<String> = nodes
            .iter()
            .map(|n| n.as_str().filter(|n| !n.is_empty()).map(str::to_owned))
            .collect::<Option<_>>()?;
        let edges: Vec<(String, String)> = edges
            .iter()
            .map(|e| match e.as_array()?.as_slice() {
                [a, b] => Some((a.as_str()?.to_owned(), b.as_str()?.to_owned())),
                _ => None,
            })
            .collect::<Option<_>>()?;
        let fine = nodes.iter().collect::<BTreeSet<_>>().len() == nodes.len()
            && edges.iter().collect::<BTreeSet<_>>().len() == edges.len()
            && edges
                .iter()
                .all(|(a, b)| a != b && nodes.contains(a) && nodes.contains(b));
        fine.then_some(Graph { nodes, edges })
    }

    pub fn json(&self) -> Value {
        json!({"nodes": self.nodes, "edges": self.edges})
    }

    pub fn has(&self, id: &str) -> bool {
        self.nodes.iter().any(|n| n == id)
    }
    fn feeding(&self, id: &str) -> Vec<String> {
        let to = |e: &&(String, String)| e.1 == id;
        self.edges.iter().filter(to).map(|e| e.0.clone()).collect()
    }
    fn out(&self, id: &str) -> Vec<String> {
        let from = |e: &&(String, String)| e.0 == id;
        self.edges
            .iter()
            .filter(from)
            .map(|e| e.1.clone())
            .collect()
    }
    fn walk(&self, id: &str, next: impl Fn(&str) -> Vec<String>) -> BTreeSet<String> {
        let (mut seen, mut left) = (BTreeSet::new(), next(id));
        while let Some(one) = left.pop() {
            if seen.insert(one.clone()) {
                left.extend(next(&one));
            }
        }
        seen
    }
    /// Everything that comes after a node; the node itself only when it goes around.
    pub fn after(&self, id: &str) -> BTreeSet<String> {
        self.walk(id, |n| self.out(n))
    }
    pub fn before(&self, id: &str) -> BTreeSet<String> {
        self.walk(id, |n| self.feeding(n))
    }
    fn around(&self) -> Option<&String> {
        self.nodes.iter().find(|n| self.after(n).contains(*n))
    }
    fn link(&mut self, from: &str, to: &str) {
        let edge = (from.to_owned(), to.to_owned());
        if from != to && self.has(from) && self.has(to) && !self.edges.contains(&edge) {
            self.edges.push(edge);
        }
    }
    fn cut(&mut self, gone: impl Fn(&str, &str) -> bool) {
        self.edges.retain(|(a, b)| !gone(a, b));
    }
    fn drop_node(&mut self, id: &str) {
        self.nodes.retain(|n| n != id);
        self.cut(|a, b| a == id || b == id);
    }

    /// The nodes in columns: each one after the last of those it comes from. Only for a graph that does not go around.
    pub fn columns(&self) -> Vec<Vec<String>> {
        let mut left = self.nodes.clone();
        let mut columns = Vec::new();
        while !left.is_empty() {
            let (now, later): (Vec<_>, Vec<_>) = left
                .iter()
                .cloned()
                .partition(|n| self.feeding(n).iter().all(|p| !left.contains(p)));
            if now.is_empty() {
                columns.push(later);
                break;
            }
            columns.push(now);
            left = later;
        }
        columns
    }
}

/// What a graph is checked against: the preset it comes from and every block it may have.
pub struct Rules<'a> {
    preset: Graph,
    library: &'a [Value],
}

impl<'a> Rules<'a> {
    pub fn new(base: &Value, library: &'a [Value]) -> Rules<'a> {
        Rules {
            preset: Graph::of(base),
            library,
        }
    }

    fn block(&self, id: &str) -> &Value {
        self.library
            .iter()
            .find(|b| b["id"] == id)
            .unwrap_or(&Value::Null)
    }
    fn is(&self, id: &str, kind: &str) -> bool {
        self.block(id)["kind"] == kind
    }
    fn is_backup(&self, id: &str) -> bool {
        self.is(id, "copy") && self.block(id)["disk"] == "archive"
    }
    fn first(&self, graph: &Graph, fits: impl Fn(&str) -> bool) -> Option<String> {
        graph.nodes.iter().find(|n| fits(n)).cloned()
    }
    fn source(&self, graph: &Graph) -> Option<String> {
        self.first(graph, |n| self.is(n, "source"))
    }
    fn backup(&self, graph: &Graph) -> Option<String> {
        self.first(graph, |n| self.is_backup(n))
    }
    fn working(&self, graph: &Graph) -> Option<String> {
        self.first(graph, |n| self.is(n, "copy") && !self.is_backup(n))
    }
    fn copies(&self, graph: &Graph) -> Vec<String> {
        let copy = |n: &&String| self.is(n, "copy");
        graph.nodes.iter().filter(copy).cloned().collect()
    }

    /// The person can take this step away. The rest always happens, so it is always drawn.
    pub fn removable(block: &Value) -> bool {
        match text(block, "kind") {
            "copy" => block["disk"] != "archive",
            "exit" => block["id"] == "clean_card",
            "action" => block["step"] == "manual",
            _ => block["id"] == TYPE,
        }
    }

    /// Where a node comes from when nobody said it.
    fn natural(&self, graph: &Graph, id: &str) -> Vec<String> {
        let known = |all: Vec<String>| -> Vec<String> {
            all.into_iter().filter(|n| graph.has(n)).collect()
        };
        let backup = self.backup(graph).unwrap_or_default();
        let to_backup = || {
            let mut all = known(graph.feeding(&backup));
            all.retain(|n| n != TYPE && n != id && !graph.after(id).contains(n));
            if all.is_empty() {
                all = known(self.preset.feeding(&backup));
            }
            if all.is_empty() {
                all.extend(self.source(graph));
            }
            all
        };
        if self.is(id, "source") {
            return Vec::new();
        }
        if id == TYPE || self.is_backup(id) {
            return to_backup();
        }
        if self.is(id, "copy") {
            return if graph.has(TYPE) {
                vec![TYPE.to_owned()]
            } else {
                to_backup()
            };
        }
        if self.is(id, "exit") {
            return self.copies(graph);
        }
        let preset = known(self.preset.feeding(id));
        if !preset.is_empty() {
            return preset;
        }
        // A manual step goes at the end of what is already connected.
        let start = self.source(graph).unwrap_or_default();
        let connected = graph.after(&start);
        graph
            .nodes
            .iter()
            .filter(|n| connected.contains(*n) && graph.out(n).is_empty())
            .cloned()
            .collect()
    }

    /// Everything wrong with a graph, as `{block, code, other?, fix?}`; `fix` is the graph without that problem.
    pub fn problems(&self, graph: &Graph) -> Vec<Value> {
        let problem = |block: &str, code: &str| json!({"block": block, "code": code});
        let mut found = Vec::new();
        for id in &graph.nodes {
            if self.block(id).is_null() {
                found.push(problem(id, "unknown_block"));
            }
        }
        for id in &self.preset.nodes {
            if !graph.has(id) && !Self::removable(self.block(id)) {
                found.push(problem(id, "missing_step"));
            }
        }
        if !found.is_empty() {
            return found;
        }
        if let Some(id) = graph.around() {
            return vec![problem(id, "goes_around")];
        }
        let (Some(source), Some(backup)) = (self.source(graph), self.backup(graph)) else {
            return vec![problem("", "invalid_graph")];
        };
        let mut say = |block: &str, code: &str, other: Option<&str>, fix: Option<Graph>| {
            let mut one = problem(block, code);
            if let Some(other) = other {
                one["other"] = json!(other);
            }
            if let Some(fix) = fix.filter(|f| f != graph && f.around().is_none()) {
                one["fix"] = fix.json();
            }
            found.push(one);
        };
        if !graph.feeding(&source).is_empty() {
            let mut fix = graph.clone();
            fix.cut(|_, b| b == source);
            say(&source, "before_source", None, Some(fix));
        }
        let connected = graph.after(&source);
        for id in graph.nodes.iter().filter(|n| **n != source) {
            if !connected.contains(id) {
                let mut fix = graph.clone();
                for from in self.natural(graph, id) {
                    fix.link(&from, id);
                }
                say(id, "loose", None, Some(fix));
            }
        }
        // The steps that always happen keep the order of the preset.
        let fixed: Vec<&String> = self
            .preset
            .nodes
            .iter()
            .filter(|n| !Self::removable(self.block(n)))
            .collect();
        for id in fixed.iter().filter(|n| connected.contains(**n)) {
            let (due, has) = (self.preset.before(id), graph.before(id));
            let late = fixed
                .iter()
                .rev()
                .find(|a| ***a != source && due.contains(**a) && !has.contains(**a));
            if let Some(first) = late {
                let mut fix = graph.clone();
                let after = graph.after(id);
                fix.cut(|a, b| b == first.as_str() && (a == id.as_str() || after.contains(a)));
                if fix.feeding(first).is_empty() {
                    for from in self.preset.feeding(first) {
                        fix.link(&from, first);
                    }
                }
                fix.link(first, id);
                say(id, "out_of_order", Some(first), Some(fix));
            }
        }
        if graph.has(TYPE) {
            let ruled = graph.after(TYPE);
            if ruled.contains(&backup) {
                let mut fix = graph.clone();
                fix.cut(|a, b| b == backup && (a == TYPE || ruled.contains(a)));
                for from in graph.feeding(TYPE) {
                    fix.link(&from, &backup);
                }
                say(&backup, "backup_filtered", None, Some(fix));
            }
            match self.working(graph) {
                None => {
                    let mut fix = graph.clone();
                    fix.drop_node(TYPE);
                    say(TYPE, "filters_nothing", None, Some(fix));
                }
                Some(work) if !ruled.contains(&work) => {
                    let mut fix = graph.clone();
                    let late = graph.after(&work);
                    fix.cut(|a, b| b == work || (b == TYPE && (a == work || late.contains(a))));
                    if fix.feeding(TYPE).is_empty() {
                        for from in graph.feeding(&work) {
                            fix.link(&from, TYPE);
                        }
                    }
                    fix.link(TYPE, &work);
                    say(TYPE, "filters_nothing", None, Some(fix));
                }
                Some(work) => {
                    let open = |n: &str| n != TYPE && !ruled.contains(n);
                    if graph.feeding(&work).iter().any(|n| open(n)) {
                        let mut fix = graph.clone();
                        fix.cut(|a, b| b == work && open(a));
                        say(&work, "filter_skipped", None, Some(fix));
                    }
                }
            }
        }
        for exit in graph.nodes.iter().filter(|n| self.is(n, "exit")) {
            let (before, after) = (graph.before(exit), graph.after(exit));
            for copy in self.copies(graph) {
                let mut fix = graph.clone();
                if after.contains(&copy) {
                    fix.cut(|a, b| b == copy && (a == exit || after.contains(a)));
                    if fix.feeding(&copy).is_empty() {
                        for from in self.natural(&fix, &copy) {
                            fix.link(&from, &copy);
                        }
                    }
                    fix.link(&copy, exit);
                    say(&copy, "after_exit", Some(exit), Some(fix));
                } else if !before.contains(&copy) {
                    fix.link(&copy, exit);
                    say(exit, "cleans_early", Some(&copy), Some(fix));
                }
            }
        }
        found
    }

    fn named(&self, graph: &Graph) -> BTreeSet<(String, String)> {
        self.problems(graph)
            .iter()
            .map(|p| (text(p, "block").to_owned(), text(p, "code").to_owned()))
            .collect()
    }
    /// The graph with its problems solved one after another, as far as they can be.
    fn settled(&self, mut graph: Graph) -> Graph {
        for _ in 0..12 {
            let problems = self.problems(&graph);
            let Some(fix) = problems.iter().find_map(|p| Graph::parse(&p["fix"])) else {
                break;
            };
            graph = fix;
        }
        graph
    }

    /// Where a connection pulled from each node can be left.
    pub fn targets(&self, graph: &Graph) -> Value {
        let known = self.named(graph);
        let mut all = Map::new();
        for from in &graph.nodes {
            let fits: Vec<&String> = graph
                .nodes
                .iter()
                .filter(|to| {
                    let mut next = graph.clone();
                    next.link(from, to);
                    next != *graph && !self.is(to, "source") && self.named(&next).is_subset(&known)
                })
                .collect();
            all.insert(from.clone(), json!(fits));
        }
        Value::Object(all)
    }

    /// The nodes that can be added, with the graph each place gives: `{node, from, to, graph}`. Without `from`, where it
    /// goes by itself; with both, in the middle of that connection; with `from` alone, after it.
    pub fn additions(&self, graph: &Graph) -> Value {
        let known = self.named(graph);
        let mut found = Vec::new();
        for block in self.library {
            let id = text(block, "id");
            if graph.has(id) {
                continue;
            }
            let mut offer = |from: Option<&str>, to: Option<&str>| {
                let mut next = graph.clone();
                next.nodes.push(id.to_owned());
                if let Some(from) = from {
                    next.link(from, id);
                }
                if let (Some(from), Some(to)) = (from, to) {
                    next.cut(|a, b| a == from && b == to);
                    next.link(id, to);
                }
                if from.is_none() && self.is(id, "exit") {
                    // What the person does after the copies goes on after the cleanup.
                    let copies = self.copies(graph);
                    let later: BTreeSet<String> =
                        copies.iter().flat_map(|c| graph.out(c)).collect();
                    for step in later.iter().filter(|s| self.is(s, "action")) {
                        next.cut(|a, b| b == step && copies.iter().any(|c| c == a));
                        next.link(id, step);
                    }
                }
                let next = self.settled(next);
                let start = self.source(graph).unwrap_or_default();
                let placed = next.after(from.unwrap_or(&start)).contains(id)
                    && to.is_none_or(|to| next.after(id).contains(to));
                if next.has(id) && placed && self.named(&next).is_subset(&known) {
                    found.push(json!({"node": id, "from": from, "to": to, "graph": next.json()}));
                }
            };
            offer(None, None);
            for (from, to) in &graph.edges {
                offer(Some(from), Some(to));
            }
            for from in &graph.nodes {
                offer(Some(from), None);
            }
        }
        json!(found)
    }

    /// The graph without each node that can be taken away: what came before it goes on to what came after.
    pub fn removals(&self, graph: &Graph) -> Value {
        let clean = self.problems(graph).is_empty();
        let mut all = Map::new();
        for id in &graph.nodes {
            if !Self::removable(self.block(id)) {
                continue;
            }
            let mut next = graph.clone();
            next.drop_node(id);
            for from in graph.feeding(id) {
                for to in graph.out(id) {
                    if !next.after(&from).contains(&to) {
                        next.link(&from, &to);
                    }
                }
            }
            if clean {
                next = self.settled(next);
            }
            all.insert(id.clone(), next.json());
        }
        Value::Object(all)
    }
}

/// What a source's files pass on their way to the working copy: `None` when nothing filters them.
pub fn filter(flow: &Value) -> Option<Value> {
    let blocks = || {
        flow["stages"]
            .as_array()
            .into_iter()
            .flatten()
            .flat_map(|s| s.as_array().into_iter().flatten())
    };
    blocks().find(|b| b["kind"] == "copy" && b["disk"] != "archive" && b["off"] != true)?;
    let options = &blocks().find(|b| b["id"] == TYPE)?["options"];
    let kinds: Vec<&str> = ["video", "photo", "audio"]
        .into_iter()
        .filter(|k| options[*k] == true)
        .collect();
    Some(json!({"kinds": kinds, "photos": options["photos"]}))
}

pub fn parsed(value: &Value) -> Result<Graph> {
    Graph::parse(value).ok_or_else(|| Error::new("invalid_flow", "Invalid flow graph"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::template;
    use crate::variants::library;

    fn preset(id: &str) -> (Value, Vec<Value>) {
        let recipe = template();
        let raw = recipe["flows"]
            .as_array()
            .unwrap()
            .iter()
            .find(|f| f["id"] == id)
            .unwrap();
        let flow = crate::flows::generate(&recipe, raw).unwrap();
        let library = library(&recipe, &flow);
        (flow, library)
    }

    fn graph(text: &str) -> Graph {
        let mut nodes: Vec<String> = Vec::new();
        let mut edges = Vec::new();
        for line in text.split(',') {
            let path: Vec<&str> = line.split('>').map(str::trim).collect();
            for node in &path {
                if !nodes.iter().any(|n| n == node) {
                    nodes.push((*node).to_owned());
                }
            }
            for pair in path.windows(2) {
                edges.push((pair[0].to_owned(), pair[1].to_owned()));
            }
        }
        Graph { nodes, edges }
    }

    fn codes(rules: &Rules, graph: &Graph) -> Vec<(String, String)> {
        rules.named(graph).into_iter().collect()
    }
    fn one(block: &str, code: &str) -> Vec<(String, String)> {
        vec![(block.to_owned(), code.to_owned())]
    }

    #[test]
    fn every_preset_that_plans_is_a_valid_graph() {
        for id in ["camera", "stalker", "photos", "audio", "drone"] {
            let (flow, library) = preset(id);
            let rules = Rules::new(&flow, &library);
            let own = Graph::of(&flow);
            assert!(rules.problems(&own).is_empty(), "{id}");
            assert_eq!(Graph::parse(&own.json()).unwrap(), own, "{id}");
            // Drawn from its connections it is the same as from its stages.
            let stages: Vec<Vec<&str>> = flow["stages"]
                .as_array()
                .unwrap()
                .iter()
                .map(|s| {
                    s.as_array()
                        .unwrap()
                        .iter()
                        .map(|b| text(b, "id"))
                        .collect()
                })
                .collect();
            assert_eq!(own.columns(), stages, "{id}");
        }
    }

    #[test]
    fn what_a_connection_cannot_do_is_named_and_solved() {
        let (flow, library) = preset("camera");
        let rules = Rules::new(&flow, &library);
        for (drawn, block, code) in [
            // The card is cleaned before the copy for editing.
            (
                "card > assign > archive > clean_card > edit, assign > work > edit",
                "clean_card",
                "cleans_early",
            ),
            (
                "card > assign > archive > clean_card > work > edit",
                "work",
                "after_exit",
            ),
            (
                "card > assign > type > archive > clean_card, type > work > clean_card",
                "archive",
                "backup_filtered",
            ),
            (
                "card > assign > archive > clean_card, assign > work > clean_card, assign > type",
                "type",
                "filters_nothing",
            ),
            (
                "card > assign > archive > clean_card, assign > type, clean_card > edit",
                "type",
                "filters_nothing",
            ),
            (
                "card > assign > archive > clean_card, assign > type > work > clean_card, assign > work",
                "work",
                "filter_skipped",
            ),
            (
                "card > archive > assign > work > clean_card",
                "archive",
                "out_of_order",
            ),
            (
                "card > assign > archive > clean_card, edit",
                "edit",
                "loose",
            ),
            (
                "card > assign > archive, clean_card > edit",
                "clean_card",
                "loose",
            ),
        ] {
            let drawn = graph(drawn);
            let found = codes(&rules, &drawn);
            assert!(
                found.contains(&(block.to_owned(), code.to_owned())),
                "{code}: {found:?}"
            );
            let fixed = rules.settled(drawn);
            assert!(rules.problems(&fixed).is_empty(), "{code}: {fixed:?}");
        }
    }

    #[test]
    fn the_steps_that_always_happen_stay() {
        let (flow, library) = preset("camera");
        let rules = Rules::new(&flow, &library);
        assert_eq!(
            codes(&rules, &graph("card > assign > work > edit")),
            one("archive", "missing_step")
        );
        assert_eq!(
            codes(&rules, &graph("card > archive")),
            one("assign", "missing_step")
        );
        assert_eq!(
            codes(&rules, &graph("card > assign > archive > kyu > magic")),
            one("magic", "unknown_block")
        );
        let around = graph("card > assign > archive > edit > assign");
        assert_eq!(rules.problems(&around)[0]["code"], "goes_around");
        // Stalker is always a whole session: there is no filter to add, and what frees the original stays.
        let (flow, library) = preset("stalker");
        let rules = Rules::new(&flow, &library);
        assert!(library.iter().all(|b| b["id"] != TYPE));
        let own = Graph::of(&flow);
        assert_eq!(
            rules
                .removals(&own)
                .as_object()
                .unwrap()
                .keys()
                .collect::<Vec<_>>(),
            ["work"]
        );
    }

    #[test]
    fn only_what_fits_can_be_connected_added_or_removed() {
        let (flow, library) = preset("camera");
        let rules = Rules::new(&flow, &library);
        let own = Graph::of(&flow);
        let targets = rules.targets(&own);
        assert_eq!(targets["clean_card"], json!([]));
        assert_eq!(targets["archive"], json!(["work", "edit"]));
        assert_eq!(
            targets["card"],
            json!(["archive", "work", "clean_card", "edit"])
        );
        let additions = rules.additions(&own);
        let at = |node: &str, from: Value, to: Value| {
            additions
                .as_array()
                .unwrap()
                .iter()
                .find(|a| a["node"] == node && a["from"] == from && a["to"] == to)
                .map(|a| Graph::parse(&a["graph"]).unwrap())
        };
        // By itself, over its connection or after what comes before it, the filter ends in the same place.
        for (from, to) in [
            (Value::Null, Value::Null),
            (json!("assign"), json!("work")),
            (json!("assign"), Value::Null),
        ] {
            let with = at(TYPE, from, to).unwrap();
            assert_eq!(with.feeding("work"), [TYPE]);
            assert_eq!(with.feeding(TYPE), ["assign"]);
            assert_eq!(with.feeding("archive"), ["assign"]);
        }
        assert!(at(TYPE, json!("assign"), json!("archive")).is_none());
        assert!(at(TYPE, json!("clean_card"), json!("edit")).is_none());
        assert!(at("kyu", json!("clean_card"), json!("edit")).is_some());

        // Without the copy for editing, its filter goes too; and it comes back where it was.
        let filtered = at(TYPE, Value::Null, Value::Null).unwrap();
        let lean = Graph::parse(&rules.removals(&filtered)["work"]).unwrap();
        assert!(!lean.has("work") && !lean.has(TYPE) && rules.problems(&lean).is_empty());
        let whole = Graph::parse(&rules.removals(&filtered)[TYPE]).unwrap();
        assert_eq!(
            whole.edges.iter().collect::<BTreeSet<_>>(),
            own.edges.iter().collect::<BTreeSet<_>>()
        );
        let bare = Graph::parse(&rules.removals(&own)["clean_card"]).unwrap();
        let again = rules.additions(&bare);
        let again = again.as_array().unwrap().iter();
        let again =
            Graph::parse(&again.clone().find(|a| a["node"] == "clean_card").unwrap()["graph"]);
        assert_eq!(
            again.unwrap().edges.iter().collect::<BTreeSet<_>>(),
            own.edges.iter().collect::<BTreeSet<_>>()
        );
    }

    #[test]
    fn a_broken_shape_is_not_a_graph() {
        for bad in [
            json!(null),
            json!({"nodes": ["a"]}),
            json!({"nodes": ["a", "a"], "edges": []}),
            json!({"nodes": ["a"], "edges": [["a", "a"]]}),
            json!({"nodes": ["a"], "edges": [["a", "b"]]}),
            json!({"nodes": ["a", "b"], "edges": [["a", "b"], ["a", "b"]]}),
            json!({"nodes": ["a", "b"], "edges": [["a", "b", "c"]]}),
        ] {
            assert!(Graph::parse(&bad).is_none(), "{bad}");
        }
    }
}
