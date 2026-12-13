// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (C) 2026 AQuantum Reader contributors.
//! One import at a time. A preview plans one file, one folder, or images for
//! one comic, and keeps that plan server-side, because every bridge call opens a new
//! session; clients edit labels and identity lists, never paths. The user
//! then commits or cancels, and either way the preview's staging ends. A
//! preview the app never finished stays as counted residue.
use crate::session::Session;
use aq_application::{AppendPlacement, ImportPlan};
use aq_domain::{Catalog, CompletedImport, Format, Id};
use aq_local::{ARCHIVE_BYTES, plan_import, unpack_archive};
use serde::{Deserialize, Serialize};
use std::{
    collections::HashSet,
    fs,
    path::{Path, PathBuf},
};

#[derive(Deserialize)]
pub struct ImportSelection {
    pub target: Id,
    pub paths: Vec<PathBuf>,
}

#[derive(Clone, Serialize, Deserialize)]
pub struct BookEdit {
    pub id: Id,
    pub title: String,
    pub project: Id,
    pub resources: Vec<Id>,
}
#[derive(Clone, Serialize, Deserialize)]
pub struct ProjectEdit {
    pub id: Id,
    pub name: String,
}
#[derive(Clone, Serialize, Deserialize)]
pub struct CommitImport {
    pub task: Id,
    pub base_revision: u64,
    pub target: Id,
    pub books: Vec<BookEdit>,
    pub projects: Vec<ProjectEdit>,
    #[serde(default)]
    pub skip_issues: bool,
    pub append: Option<AppendPlacement>,
}

fn error(e: impl std::fmt::Display) -> String {
    e.to_string()
}
fn is_image(path: &Path) -> bool {
    matches!(
        path.extension()
            .and_then(|s| s.to_str())
            .unwrap_or_default()
            .to_ascii_lowercase()
            .as_str(),
        "jpg" | "jpeg" | "png" | "gif" | "webp"
    )
}

impl Session {
    pub(crate) fn task_path(&self, task: Id) -> PathBuf {
        self.staging.join(task.to_string())
    }
    /// Ends one transaction's own staging (a link is removed, never followed).
    /// Only a successful import or the user's cancel calls this; nothing else
    /// under staging is touched.
    pub(crate) fn end_staging(&self, task: Id) -> Result<(), String> {
        let path = self.task_path(task);
        if fs::symlink_metadata(&path).is_ok() {
            fs::remove_dir_all(path).map_err(error)?;
        }
        Ok(())
    }
    fn stored_plan(&self, task: Id) -> Result<ImportPlan, String> {
        let plan: ImportPlan = serde_json::from_slice(
            &fs::read(self.task_path(task).join("plan.json"))
                .map_err(|_| "导入预览已结束，请重新选择文件")?,
        )
        .map_err(error)?;
        if plan.task != task || plan.library != self.reader.catalog().map_err(error)?.id {
            return Err("任务身份或资料库不匹配".into());
        }
        Ok(plan)
    }

    /// Plans sources staged under `directory`. Archives unpack beside them;
    /// loose images become one comic. Shared by the preview and by direct
    /// imports, so both read files the same way.
    pub(crate) fn plan_sources(
        &self,
        catalog: &Catalog,
        task: Id,
        directory: &Path,
        target: Id,
        sources: &[PathBuf],
    ) -> Result<ImportPlan, String> {
        let mut sources = sources.to_vec();
        sources
            .sort_by(|a, b| aq_domain::natural_compare(&a.to_string_lossy(), &b.to_string_lossy()));
        let mut plan = ImportPlan {
            version: 1,
            task,
            library: catalog.id,
            base_revision: catalog.revision,
            target,
            projects: vec![],
            books: vec![],
            issues: vec![],
        };
        let mut images = vec![];
        let mut total = 0u64;
        for (i, source) in sources.iter().enumerate() {
            let ext = source
                .extension()
                .and_then(|s| s.to_str())
                .unwrap_or_default()
                .to_lowercase();
            let archive = matches!(ext.as_str(), "zip" | "cbz");
            let item = if archive {
                let output = directory.join(format!("archive-{i}"));
                unpack_archive(source, &output).map_err(error)?;
                let mut item =
                    plan_import(catalog, &self.library, &output, target).map_err(error)?;
                let name = source
                    .file_stem()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .to_string();
                if let Some(root) = item.projects.first_mut() {
                    root.name = name.clone();
                }
                for book in &mut item.books {
                    if book.title == format!("archive-{i}") {
                        book.title = name.clone();
                    }
                }
                item
            } else {
                plan_import(catalog, &self.library, source, target).map_err(error)?
            };
            plan.issues.extend(item.issues);
            plan.projects.extend(item.projects);
            for book in item.books {
                total = total
                    .checked_add(book.resources.iter().map(|r| r.bytes).sum::<u64>())
                    .ok_or("大小溢出")?;
                if total > ARCHIVE_BYTES {
                    return Err("单任务超过 512 MiB，请分批导入".into());
                }
                if !source.is_dir() && !archive && book.format == Format::Comic {
                    images.extend(book.resources);
                } else {
                    plan.books.push(book);
                }
            }
        }
        if !images.is_empty() {
            let title = images[0]
                .original_name
                .rsplit_once('.')
                .map(|(name, _)| name)
                .unwrap_or("图片集")
                .to_string();
            plan.books.push(aq_application::PlannedBook {
                id: Id::new_v4(),
                project: target,
                title,
                format: Format::Comic,
                resources: images,
            });
        }
        aq_local::suppress_attachment_comics(&mut plan);
        if plan.books.is_empty() {
            return Err(format!("没有可导入内容：{}", plan.issues.join("；")));
        }
        let count: usize = plan.books.iter().map(|b| b.resources.len()).sum();
        if count > 10_000 {
            return Err("任务资源超过 10000 个".into());
        }
        Ok(plan)
    }

    /// One file, one folder (it becomes a project), or several images that
    /// become (or extend) one comic.
    pub fn preview_import(&self, selection: ImportSelection) -> Result<ImportPlan, String> {
        let catalog = self.reader.catalog().map_err(error)?;
        catalog.project(selection.target).map_err(error)?;
        let paths = selection.paths;
        if paths.is_empty() {
            return Err("请选择要导入的文件".into());
        }
        if paths.len() > 1 && !paths.iter().all(|p| is_image(p)) {
            return Err("一次只导入一个文件或文件夹；多选只用于图片".into());
        }
        if paths.len() > 10_000 {
            return Err("一次最多选择 10000 张图片".into());
        }
        let folder = paths.len() == 1 && paths[0].is_dir();
        if !folder && paths.iter().any(|p| !p.is_file()) {
            return Err("所选文件不存在或不是普通文件".into());
        }
        let task = Id::new_v4();
        let directory = self.task_path(task);
        fs::create_dir(&directory).map_err(error)?;
        let plan = self
            .plan_sources(&catalog, task, &directory, selection.target, &paths)
            .inspect_err(|_| {
                // Only an empty directory goes; unpacked residue stays counted.
                let _ = fs::remove_dir(&directory);
            })?;
        aq_local::save_private_record(
            &directory.join("plan.json"),
            &serde_json::to_vec_pretty(&plan).map_err(error)?,
        )
        .map_err(error)?;
        Ok(plan)
    }

    /// Page thumbnails while the preview is open.
    pub fn preview_resource(&self, task: Id, resource: Id) -> Result<Vec<u8>, String> {
        let plan = self.stored_plan(task)?;
        let resource = plan
            .books
            .iter()
            .filter(|b| b.format == Format::Comic)
            .flat_map(|b| &b.resources)
            .find(|r| r.id == resource)
            .ok_or("预览页面不存在")?;
        aq_local::read_preview_resource(resource).map_err(error)
    }

    /// Replaying a committed import returns its result. A failed commit keeps
    /// the preview, so the user can confirm again or cancel.
    pub fn commit_import(&mut self, edits: CommitImport) -> Result<CompletedImport, String> {
        let c = self.reader.catalog().map_err(error)?;
        if let Some(done) = c.imports.iter().find(|i| i.task == edits.task) {
            return Ok(done.clone());
        }
        let mut plan = Self::edit_plan(self.stored_plan(edits.task)?, &edits)?;
        plan.books.retain(|b| !b.resources.is_empty());
        let done = self
            .reader
            .import_with_placement(&plan, edits.skip_issues, edits.append.as_ref())
            .map_err(error)?;
        // The copies are in the library now; this preview's staging is done.
        self.end_staging(edits.task)?;
        Ok(done)
    }

    /// The user gave up this preview. Its staging ends, and so does any
    /// protection a failed commit left on resources it had already copied:
    /// those stay as unreferenced copies that manual cleanup can show.
    pub fn cancel_import(&self, task: Id) -> Result<(), String> {
        let c = self.reader.catalog().map_err(error)?;
        if !c.imports.iter().any(|i| i.task == task) {
            self.reader.blobs.release_import_pins(task).map_err(error)?;
        }
        self.end_staging(task)
    }

    fn edit_plan(mut plan: ImportPlan, edits: &CommitImport) -> Result<ImportPlan, String> {
        plan.base_revision = edits.base_revision;
        // Every planned item stays represented; exclusions are explicit empty
        // resource lists. Resources can only be permuted/subselected, never forged.
        if edits.books.len() != plan.books.len() || edits.projects.len() != plan.projects.len() {
            return Err("编辑条目不完整，请重新预览".into());
        }
        let mut seen = HashSet::new();
        for edit in &edits.projects {
            if !seen.insert(edit.id) {
                return Err("项目重复".into());
            }
            let project = plan
                .projects
                .iter_mut()
                .find(|p| p.id == edit.id)
                .ok_or("项目已失效")?;
            project.name = aq_domain::valid_name(&edit.name).map_err(error)?;
            if project.parent == plan.target {
                project.parent = edits.target;
            }
        }
        seen.clear();
        for edit in &edits.books {
            if !seen.insert(edit.id) {
                return Err("文件重复".into());
            }
            let book = plan
                .books
                .iter_mut()
                .find(|b| b.id == edit.id)
                .ok_or("文件已失效")?;
            book.title = aq_domain::valid_name(&edit.title).map_err(error)?;
            book.project = edit.project;
            let mut resources = std::collections::HashMap::new();
            for r in std::mem::take(&mut book.resources) {
                resources.insert(r.id, r);
            }
            book.resources = edit
                .resources
                .iter()
                .map(|id| resources.remove(id).ok_or("预览页重复或已失效"))
                .collect::<Result<_, _>>()?;
        }
        plan.target = edits.target;
        Ok(plan)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn edits(plan: &ImportPlan) -> CommitImport {
        CommitImport {
            task: plan.task,
            base_revision: plan.base_revision,
            target: plan.target,
            books: plan
                .books
                .iter()
                .map(|b| BookEdit {
                    id: b.id,
                    title: b.title.clone(),
                    project: b.project,
                    resources: b.resources.iter().map(|r| r.id).collect(),
                })
                .collect(),
            projects: plan
                .projects
                .iter()
                .map(|p| ProjectEdit {
                    id: p.id,
                    name: p.name.clone(),
                })
                .collect(),
            skip_issues: false,
            append: None,
        }
    }
    fn preview(session: &Session, paths: Vec<PathBuf>) -> Result<ImportPlan, String> {
        let target = session.reader.catalog().unwrap().inbox;
        session.preview_import(ImportSelection { target, paths })
    }
    #[test]
    fn edited_preview_commits_once_and_ends_its_staging() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("original.txt");
        fs::write(&source, "first\n\nsecond").unwrap();
        let mut session = Session::open(&temp.path().join("app")).unwrap();
        let plan = preview(&session, vec![source.clone()]).unwrap();
        assert!(session.reader.catalog().unwrap().books.is_empty());
        assert!(session.task_path(plan.task).join("plan.json").is_file());
        let mut change = edits(&plan);
        change.books[0].title = "edited title".into();
        let mut forged = change.clone();
        forged.books[0].resources[0] = Id::new_v4();
        assert!(session.commit_import(forged).is_err());
        assert!(session.reader.catalog().unwrap().books.is_empty());
        let done = session.commit_import(change.clone()).unwrap();
        let catalog = session.reader.catalog().unwrap();
        assert_eq!(catalog.book(done.books[0]).unwrap().title, "edited title");
        assert!(!session.task_path(plan.task).exists());
        // A repeated confirm returns the same result and imports nothing new.
        assert_eq!(session.commit_import(change).unwrap().books, done.books);
        assert_eq!(session.reader.catalog().unwrap().books.len(), 1);
        assert_eq!(fs::read_to_string(source).unwrap(), "first\n\nsecond");
    }
    #[test]
    fn stale_or_changed_previews_never_partially_commit_and_cancel_ends_them() {
        let temp = tempfile::tempdir().unwrap();
        let source = temp.path().join("original.txt");
        fs::write(&source, "original").unwrap();
        let mut session = Session::open(&temp.path().join("app")).unwrap();
        let plan = preview(&session, vec![source.clone()]).unwrap();
        let inbox = plan.target;
        session.reader.create_project(inbox, "new project").unwrap();
        assert!(session.commit_import(edits(&plan)).is_err());
        let mut current = edits(&plan);
        current.base_revision = session.reader.catalog().unwrap().revision;
        fs::write(&source, "changed").unwrap();
        assert!(session.commit_import(current.clone()).is_err());
        assert!(session.reader.catalog().unwrap().books.is_empty());
        // The failed commit kept the preview for another try or a cancel.
        assert!(session.task_path(plan.task).join("plan.json").is_file());
        session.cancel_import(plan.task).unwrap();
        assert!(!session.task_path(plan.task).exists());
        assert!(session.commit_import(current).is_err());
        assert!(session.reader.catalog().unwrap().books.is_empty());
        assert_eq!(fs::read_to_string(source).unwrap(), "changed");
        // Cancelling again, or after an import finished, changes nothing.
        session.cancel_import(plan.task).unwrap();
    }
    #[test]
    fn one_import_takes_one_file_one_folder_or_images_for_one_comic() {
        let temp = tempfile::tempdir().unwrap();
        let mut session = Session::open(&temp.path().join("app")).unwrap();
        let [a, b, x, y] = ["a.txt", "b.txt", "x.png", "y.png"].map(|n| temp.path().join(n));
        for path in [&a, &b, &x, &y] {
            fs::write(path, "data").unwrap();
        }
        let [empty, folder] = ["empty", "folder"].map(|n| temp.path().join(n));
        fs::create_dir(&empty).unwrap();
        fs::create_dir_all(folder.join("part")).unwrap();
        fs::write(folder.join("part/c.txt"), "chapter").unwrap();
        assert!(preview(&session, vec![]).is_err());
        assert!(preview(&session, vec![a.clone(), b]).is_err());
        assert!(preview(&session, vec![a.clone(), x.clone()]).is_err());
        assert!(preview(&session, vec![folder.clone(), a]).is_err());
        assert!(preview(&session, vec![temp.path().join("missing.txt")]).is_err());
        assert!(preview(&session, vec![empty]).is_err());
        let comic = preview(&session, vec![y, x]).unwrap();
        assert_eq!(comic.books.len(), 1);
        assert_eq!(comic.books[0].resources[0].original_name, "x.png");
        // Rejected selections leave no staging behind.
        let staged: Vec<_> = fs::read_dir(&session.staging).unwrap().collect();
        assert_eq!(staged.len(), 1);
        session.cancel_import(comic.task).unwrap();
        // A folder is one selection: it becomes a project with its subfolders.
        let plan = preview(&session, vec![folder.clone()]).unwrap();
        assert_eq!(plan.books.len(), 1);
        let done = session.commit_import(edits(&plan)).unwrap();
        let catalog = session.reader.catalog().unwrap();
        let book = catalog.book(done.books[0]).unwrap();
        let part = catalog.project(book.project).unwrap();
        assert_eq!(part.name, "part");
        let root = catalog.project(part.parent.unwrap()).unwrap();
        assert_eq!(
            (root.name.as_str(), root.parent),
            ("folder", Some(catalog.inbox))
        );
        assert!(!session.task_path(plan.task).exists());
        assert_eq!(
            fs::read_to_string(folder.join("part/c.txt")).unwrap(),
            "chapter"
        );
    }
}
