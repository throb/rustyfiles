use crate::{sequence, model::{self, Asset, raster::{self, Camera}}};
use std::{path::Path, sync::Arc};

#[derive(uniffi::Record)]
pub struct FrameList {
    pub paths: Vec<String>,
    pub numbers: Vec<u64>,
    pub position: u64,
    pub ranges: String,
    pub missing: String,
}

#[uniffi::export]
pub fn scan_frames(path: String) -> Option<FrameList> {
    let seq = sequence::scan(Path::new(&path))?;
    let (numbers, paths) = seq.frames.into_iter().map(|(n,p)| (n,p.display().to_string())).unzip();
    Some(FrameList { paths, numbers, position: seq.index as u64, ranges: seq.runs, missing: seq.gaps })
}

#[derive(Clone, uniffi::Record)]
pub struct Bgra {
    pub width: u32,
    pub height: u32,
    pub data: Vec<u8>,
}

#[derive(uniffi::Object)]
pub struct ScenePreview(Asset);

#[uniffi::export]
pub fn open_scene_preview(path: String) -> Option<Arc<ScenePreview>> {
    let path = Path::new(&path);
    let ext = path.extension()?.to_str()?.to_ascii_lowercase();
    model::read(path, &ext).ok().map(|a| Arc::new(ScenePreview(a)))
}

#[uniffi::export]
impl ScenePreview {
    pub fn render(&self, yaw: f32, pitch: f32, zoom: f32, wire: bool) -> Bgra {
        match &self.0 {
            Asset::Picture(pic) => pic.clone(),
            Asset::Geometry(mesh) => raster::draw(mesh, Camera { yaw, pitch, zoom, wire }),
        }
    }
}
