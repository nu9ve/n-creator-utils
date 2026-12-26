//! §2: the catalog. What the suite has tried and may download, each with its revision, sizes, hashes and license.

use crate::{Failure, Result};
use serde_json::Value;

pub const CONTRACT: &str = "nu9ve-models-catalog/1";
/// The one that comes with this crate.
pub const BUILT_IN: &str = include_str!("../../../data/models-catalog-v1.json");

/// One file to download.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct File {
    pub path: String,
    pub url: String,
    pub bytes: u64,
    pub sha256: String,
}

/// Something the store keeps in a folder of its own: a model, or a runner for this system.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Item {
    pub id: String,
    pub revision: String,
    pub files: Vec<File>,
    /// The single file is an archive, kept unpacked.
    pub archive: bool,
}

impl Item {
    pub fn bytes(&self) -> u64 {
        self.files.iter().map(|f| f.bytes).sum()
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Model {
    pub item: Item,
    pub task: String,
    pub title: String,
    pub runner: String,
    pub license: String,
    pub commercial: bool,
    /// BCP 47 languages, or `*` for many.
    pub languages: Vec<String>,
    pub memory_bytes: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Runner {
    pub id: String,
    pub title: String,
    pub license: String,
    /// The name of its program, without the ending of the system.
    pub program: String,
    /// Its build for this system. `None`: the person installs it, if they want it.
    pub item: Option<Item>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Catalog {
    pub models: Vec<Model>,
    pub runners: Vec<Runner>,
    defaults: Vec<(String, String)>,
}

fn bad(what: &str) -> Failure {
    Failure::new("bad_catalog", what)
}

fn text(v: &Value, key: &str) -> Result<String> {
    v[key]
        .as_str()
        .filter(|t| !t.is_empty() && t.len() <= 512 && !t.chars().any(char::is_control))
        .map(str::to_owned)
        .ok_or_else(|| bad(key))
}

/// A name that is one folder or file on every system.
fn name(v: &Value, key: &str) -> Result<String> {
    let text = text(v, key)?;
    let plain = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-');
    (text.len() <= 128
        && text.starts_with(|c: char| c.is_ascii_alphanumeric())
        && text.chars().all(plain))
    .then_some(text)
    .ok_or_else(|| bad(key))
}

fn number(v: &Value, key: &str) -> Result<u64> {
    v[key].as_u64().filter(|n| *n > 0).ok_or_else(|| bad(key))
}

/// Only `https`, or this same machine, which is where a test serves from.
fn url(v: &Value) -> Result<String> {
    text(v, "url").and_then(|url| {
        (url.starts_with("https://") || url.starts_with("http://127.0.0.1:"))
            .then_some(url)
            .ok_or_else(|| bad("url"))
    })
}

fn file(v: &Value) -> Result<File> {
    let sha256 = text(v, "sha256")?;
    if sha256.len() != 64
        || !sha256
            .bytes()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
    {
        return Err(bad("sha256"));
    }
    Ok(File {
        path: name(v, "path")?,
        url: url(v)?,
        bytes: number(v, "bytes")?,
        sha256,
    })
}

fn rows<'a>(v: &'a Value, key: &str) -> Result<&'a Vec<Value>> {
    v[key].as_array().ok_or_else(|| bad(key))
}

impl Catalog {
    pub fn built_in() -> Self {
        Self::parse(BUILT_IN.as_bytes()).expect("the catalog of this crate is checked by its tests")
    }

    /// `bad_catalog`, with the field, when it does not hold.
    pub fn parse(bytes: &[u8]) -> Result<Self> {
        let v: Value = serde_json::from_slice(bytes).map_err(|_| bad("json"))?;
        if v["contract"] != CONTRACT {
            return Err(bad("contract"));
        }
        let runners = rows(&v, "runners")?
            .iter()
            .map(|r| {
                let (id, revision) = (name(r, "id")?, name(r, "revision")?);
                let mut item = None;
                for build in rows(r, "builds")? {
                    let file = file(build)?;
                    if build["os"] == std::env::consts::OS
                        && build["arch"] == std::env::consts::ARCH
                    {
                        item = Some(Item {
                            id: id.clone(),
                            revision: revision.clone(),
                            files: vec![file],
                            archive: true,
                        });
                    }
                }
                Ok(Runner {
                    title: text(r, "title")?,
                    license: text(r, "license")?,
                    program: name(r, "program")?,
                    id,
                    item,
                })
            })
            .collect::<Result<Vec<_>>>()?;
        let models = rows(&v, "models")?
            .iter()
            .filter(|m| m["runs"] == "local")
            .map(|m| {
                let files = rows(m, "files")?
                    .iter()
                    .map(file)
                    .collect::<Result<Vec<_>>>()?;
                if files.is_empty() {
                    return Err(bad("files"));
                }
                Ok(Model {
                    item: Item {
                        id: name(m, "id")?,
                        revision: name(m, "revision")?,
                        files,
                        archive: false,
                    },
                    task: name(m, "task")?,
                    title: text(m, "title")?,
                    runner: name(m, "runner")?,
                    license: text(m, "license")?,
                    commercial: m["commercial"].as_bool().ok_or_else(|| bad("commercial"))?,
                    languages: rows(m, "languages")?
                        .iter()
                        .filter_map(|l| l.as_str().map(str::to_owned))
                        .collect(),
                    memory_bytes: number(m, "memory_bytes")?,
                })
            })
            .collect::<Result<Vec<_>>>()?;
        let defaults = v["defaults"]
            .as_object()
            .ok_or_else(|| bad("defaults"))?
            .iter()
            .filter_map(|(task, id)| Some((task.clone(), id.as_str()?.to_owned())))
            .collect();
        let catalog = Self {
            models,
            runners,
            defaults,
        };
        for (task, id) in &catalog.defaults {
            // A model that may not be sold with is never the default.
            if !catalog
                .model(id)
                .is_some_and(|m| m.task == *task && m.commercial)
            {
                return Err(bad("defaults"));
            }
        }
        if catalog
            .models
            .iter()
            .any(|m| catalog.runner(&m.runner).is_none())
        {
            return Err(bad("runner"));
        }
        Ok(catalog)
    }

    pub fn model(&self, id: &str) -> Option<&Model> {
        self.models.iter().find(|m| m.item.id == id)
    }

    pub fn runner(&self, id: &str) -> Option<&Runner> {
        self.runners.iter().find(|r| r.id == id)
    }

    pub fn default_for(&self, task: &str) -> Option<&Model> {
        let (_, id) = self.defaults.iter().find(|(t, _)| t == task)?;
        self.model(id)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_built_in_catalog_holds() {
        let catalog = Catalog::built_in();
        let model = catalog.default_for("asr").unwrap();
        assert!(model.commercial && model.item.bytes() > 1_000_000);
        let runner = catalog.runner(&model.runner).unwrap();
        assert_eq!(
            runner.item.is_some(),
            cfg!(any(windows, target_os = "linux"))
        );
    }

    #[test]
    fn what_does_not_hold_says_which_field() {
        let of = |change: fn(&mut Value)| {
            let mut v: Value = serde_json::from_str(BUILT_IN).unwrap();
            change(&mut v);
            Catalog::parse(v.to_string().as_bytes())
                .map(drop)
                .map_err(|e| e.message)
        };
        assert_eq!(of(|_| ()), Ok(()));
        type Case = (&'static str, fn(&mut Value));
        let cases: [Case; 7] = [
            ("contract", |v| v["contract"] = "other/1".into()),
            ("url", |v| {
                v["models"][0]["files"][0]["url"] = "http://example.com/a".into()
            }),
            ("path", |v| {
                v["models"][0]["files"][0]["path"] = "../a".into()
            }),
            ("sha256", |v| {
                v["models"][0]["files"][0]["sha256"] = "ABC".into()
            }),
            ("defaults", |v| v["models"][0]["commercial"] = false.into()),
            ("defaults", |v| v["defaults"]["asr"] = "gone".into()),
            ("runner", |v| v["models"][0]["runner"] = "gone".into()),
        ];
        for (field, change) in cases {
            assert_eq!(of(change), Err(field.to_owned()));
        }
        assert_eq!(Catalog::parse(b"{").unwrap_err().code, "bad_catalog");
    }
}
