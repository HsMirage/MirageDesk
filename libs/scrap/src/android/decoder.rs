#![allow(non_camel_case_types, non_snake_case, dead_code)]

use crate::{
    android::direct_render, CodecFormat, I420ToABGR, I420ToARGB, ImageFormat, ImageRgb,
    NV12ToABGR, NV12ToARGB,
};
use base::message_proto::EncodedVideoFrames;
use hbb_common::{bail, log, ResultType};
use std::{
    os::raw::{c_char, c_int, c_void},
    ptr,
    sync::OnceLock,
};

const AMEDIA_OK: c_int = 0;
const AMEDIACODEC_INFO_TRY_AGAIN_LATER: isize = -1;
const AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED: isize = -2;
const AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED: isize = -3;
const COLOR_FORMAT_YUV420_PLANAR: i32 = 19;
const COLOR_FORMAT_YUV420_SEMIPLANAR: i32 = 21;

#[repr(C)]
#[derive(Default)]
struct AMediaCodecBufferInfo {
    offset: i32,
    size: i32,
    presentation_time_us: i64,
    flags: u32,
}

extern "C" {
    fn AMediaCodec_createDecoderByType(mime_type: *const c_char) -> *mut c_void;
    fn AMediaCodec_configure(
        codec: *mut c_void,
        format: *const c_void,
        surface: *mut c_void,
        crypto: *mut c_void,
        flags: u32,
    ) -> c_int;
    fn AMediaCodec_start(codec: *mut c_void) -> c_int;
    fn AMediaCodec_stop(codec: *mut c_void) -> c_int;
    fn AMediaCodec_delete(codec: *mut c_void) -> c_int;
    fn AMediaCodec_dequeueInputBuffer(codec: *mut c_void, timeout_us: i64) -> isize;
    fn AMediaCodec_getInputBuffer(
        codec: *mut c_void,
        idx: usize,
        out_size: *mut usize,
    ) -> *mut u8;
    fn AMediaCodec_queueInputBuffer(
        codec: *mut c_void,
        idx: usize,
        offset: i64,
        size: usize,
        time: u64,
        flags: u32,
    ) -> c_int;
    fn AMediaCodec_dequeueOutputBuffer(
        codec: *mut c_void,
        info: *mut AMediaCodecBufferInfo,
        timeout_us: i64,
    ) -> isize;
    fn AMediaCodec_getOutputBuffer(
        codec: *mut c_void,
        idx: usize,
        out_size: *mut usize,
    ) -> *mut u8;
    fn AMediaCodec_getOutputFormat(codec: *mut c_void) -> *mut c_void;
    fn AMediaCodec_releaseOutputBuffer(codec: *mut c_void, idx: usize, render: bool) -> c_int;

    fn AMediaFormat_new() -> *mut c_void;
    fn AMediaFormat_delete(format: *mut c_void) -> c_int;
    fn AMediaFormat_setString(format: *mut c_void, name: *const c_char, value: *const c_char);
    fn AMediaFormat_setInt32(format: *mut c_void, name: *const c_char, value: i32);
    fn AMediaFormat_getInt32(format: *mut c_void, name: *const c_char, out: *mut i32) -> bool;

    fn ANativeWindow_release(window: *mut c_void);
}

static HW_SUPPORT: OnceLock<(bool, bool)> = OnceLock::new();

pub fn android_hwcodec_support() -> (bool, bool) {
    *HW_SUPPORT.get_or_init(|| {
        let probe = |mime: &[u8]| -> bool {
            let codec = unsafe { AMediaCodec_createDecoderByType(mime.as_ptr() as *const c_char) };
            if codec.is_null() {
                false
            } else {
                unsafe { AMediaCodec_delete(codec) };
                true
            }
        };
        let h264 = probe(b"video/avc\0");
        let h265 = probe(b"video/hevc\0");
        log::info!("android AMediaCodec support: h264={h264}, h265={h265}");
        (h264, h265)
    })
}

pub struct AndroidHwDecoder {
    codec: *mut c_void,
    window: *mut c_void,
    surface_generation: Option<u64>,
    out_w: usize,
    out_h: usize,
    out_stride: usize,
    out_slice_height: usize,
    out_color_format: i32,
    next_pts_us: u64,
}

unsafe impl Send for AndroidHwDecoder {}

impl Drop for AndroidHwDecoder {
    fn drop(&mut self) {
        unsafe {
            if !self.codec.is_null() {
                AMediaCodec_stop(self.codec);
                AMediaCodec_delete(self.codec);
                self.codec = ptr::null_mut();
            }
            if !self.window.is_null() {
                ANativeWindow_release(self.window);
                self.window = ptr::null_mut();
            }
        }
    }
}

impl AndroidHwDecoder {
    pub fn new(format: CodecFormat) -> Option<Self> {
        let mime: &[u8] = match format {
            CodecFormat::H264 => b"video/avc\0",
            CodecFormat::H265 => b"video/hevc\0",
            _ => return None,
        };
        let surface = direct_render::acquire_current_surface();
        match Self::create(mime, surface) {
            Ok(dec) => Some(dec),
            Err(err) if surface.is_some() => {
                log::warn!("android hwcodec surface init failed, retrying buffer mode: {err}");
                Self::create(mime, None)
                    .map(|mut dec| {
                        dec.surface_generation = surface.map(|(_, g)| g);
                        dec
                    })
                    .ok()
            }
            Err(err) => {
                log::error!("android hwcodec init failed: {err}");
                None
            }
        }
    }

    fn create(mime: &[u8], surface: Option<(*mut c_void, u64)>) -> ResultType<Self> {
        let (window, generation) = match surface {
            Some((w, g)) => (w, Some(g)),
            None => (ptr::null_mut(), None),
        };
        let codec = unsafe { AMediaCodec_createDecoderByType(mime.as_ptr() as *const c_char) };
        if codec.is_null() {
            if !window.is_null() {
                unsafe { ANativeWindow_release(window) };
            }
            bail!("AMediaCodec_createDecoderByType returned null");
        }

        let fmt = unsafe { AMediaFormat_new() };
        if fmt.is_null() {
            unsafe {
                AMediaCodec_delete(codec);
                if !window.is_null() {
                    ANativeWindow_release(window);
                }
            }
            bail!("AMediaFormat_new returned null");
        }

        let (raw_w, raw_h) = direct_render::current_size();
        let width = if raw_w >= 128 { raw_w } else { 1920 };
        let height = if raw_h >= 128 { raw_h } else { 1080 };

        unsafe {
            AMediaFormat_setString(
                fmt,
                b"mime\0".as_ptr() as *const c_char,
                mime.as_ptr() as *const c_char,
            );
            AMediaFormat_setInt32(fmt, b"width\0".as_ptr() as *const c_char, width);
            AMediaFormat_setInt32(fmt, b"height\0".as_ptr() as *const c_char, height);
            AMediaFormat_setInt32(fmt, b"low-latency\0".as_ptr() as *const c_char, 1);
            AMediaFormat_setInt32(fmt, b"priority\0".as_ptr() as *const c_char, 0);
            if window.is_null() {
                AMediaFormat_setInt32(
                    fmt,
                    b"color-format\0".as_ptr() as *const c_char,
                    COLOR_FORMAT_YUV420_SEMIPLANAR,
                );
            }
        }

        let cfg_rc = unsafe { AMediaCodec_configure(codec, fmt, window, ptr::null_mut(), 0) };
        unsafe { AMediaFormat_delete(fmt) };
        if cfg_rc != AMEDIA_OK {
            unsafe {
                AMediaCodec_delete(codec);
                if !window.is_null() {
                    ANativeWindow_release(window);
                }
            }
            bail!("AMediaCodec_configure failed: {cfg_rc}");
        }

        let start_rc = unsafe { AMediaCodec_start(codec) };
        if start_rc != AMEDIA_OK {
            unsafe {
                AMediaCodec_delete(codec);
                if !window.is_null() {
                    ANativeWindow_release(window);
                }
            }
            bail!("AMediaCodec_start failed: {start_rc}");
        }

        log::info!(
            "android AMediaCodec started: surface_mode={}, {}x{}",
            !window.is_null(),
            width,
            height
        );

        Ok(Self {
            codec,
            window,
            surface_generation: generation,
            out_w: width as usize,
            out_h: height as usize,
            out_stride: width as usize,
            out_slice_height: height as usize,
            out_color_format: COLOR_FORMAT_YUV420_SEMIPLANAR,
            next_pts_us: 0,
        })
    }

    pub fn decode_frames(
        &mut self,
        frames: &EncodedVideoFrames,
        rgb: &mut ImageRgb,
        pixelbuffer: &mut bool,
    ) -> ResultType<bool> {
        if direct_render::current_generation() != self.surface_generation {
            return Ok(false);
        }
        let surface_mode = !self.window.is_null();
        *pixelbuffer = !surface_mode;

        let mut produced = false;
        let mut latest_surface_idx: Option<usize> = None;

        for frame in frames.frames.iter() {
            let data = &frame.data;
            if data.is_empty() {
                continue;
            }
            let in_idx = unsafe { AMediaCodec_dequeueInputBuffer(self.codec, 50_000) };
            if in_idx >= 0 {
                let mut cap = 0usize;
                let buf = unsafe {
                    AMediaCodec_getInputBuffer(self.codec, in_idx as usize, &mut cap)
                };
                if !buf.is_null() && data.len() <= cap {
                    unsafe {
                        ptr::copy_nonoverlapping(data.as_ptr(), buf, data.len());
                    }
                    self.next_pts_us = self.next_pts_us.wrapping_add(16_667);
                    let rc = unsafe {
                        AMediaCodec_queueInputBuffer(
                            self.codec,
                            in_idx as usize,
                            0,
                            data.len(),
                            self.next_pts_us,
                            0,
                        )
                    };
                    if rc != AMEDIA_OK {
                        log::warn!("AMediaCodec_queueInputBuffer failed: {rc}");
                    }
                } else {
                    unsafe {
                        AMediaCodec_queueInputBuffer(self.codec, in_idx as usize, 0, 0, 0, 0);
                    }
                }
            }

            let mut first_wait = true;
            loop {
                let mut info = AMediaCodecBufferInfo::default();
                let timeout_us = if first_wait { 20_000 } else { 0 };
                first_wait = false;
                let out_idx =
                    unsafe { AMediaCodec_dequeueOutputBuffer(self.codec, &mut info, timeout_us) };
                if out_idx == AMEDIACODEC_INFO_TRY_AGAIN_LATER {
                    break;
                }
                if out_idx == AMEDIACODEC_INFO_OUTPUT_BUFFERS_CHANGED {
                    continue;
                }
                if out_idx == AMEDIACODEC_INFO_OUTPUT_FORMAT_CHANGED {
                    self.update_output_format();
                    continue;
                }
                if out_idx < 0 {
                    break;
                }

                let idx = out_idx as usize;
                if surface_mode {
                    if let Some(prev) = latest_surface_idx.replace(idx) {
                        unsafe { AMediaCodec_releaseOutputBuffer(self.codec, prev, false) };
                    }
                } else {
                    let copied = self.copy_output_buffer(idx, &info, rgb);
                    unsafe { AMediaCodec_releaseOutputBuffer(self.codec, idx, false) };
                    if copied {
                        produced = true;
                    }
                }
            }
        }

        if let Some(idx) = latest_surface_idx {
            let rc = unsafe { AMediaCodec_releaseOutputBuffer(self.codec, idx, true) };
            if rc == AMEDIA_OK {
                produced = true;
            } else {
                bail!("AMediaCodec_releaseOutputBuffer(render=true) failed: {rc}");
            }
        }

        Ok(produced)
    }

    fn update_output_format(&mut self) {
        let fmt = unsafe { AMediaCodec_getOutputFormat(self.codec) };
        if fmt.is_null() {
            return;
        }
        let get_i32 = |key: &[u8]| -> Option<i32> {
            let mut val = 0i32;
            let ok = unsafe { AMediaFormat_getInt32(fmt, key.as_ptr() as *const c_char, &mut val) };
            ok.then_some(val)
        };
        let mut w = get_i32(b"width\0").unwrap_or(self.out_w as i32);
        let mut h = get_i32(b"height\0").unwrap_or(self.out_h as i32);
        let stride = get_i32(b"stride\0").unwrap_or(w).max(w);
        let slice_h = get_i32(b"slice-height\0").unwrap_or(h).max(h);
        if let Some(cf) = get_i32(b"color-format\0") {
            self.out_color_format = cf;
        }
        if let (Some(left), Some(right)) = (get_i32(b"crop-left\0"), get_i32(b"crop-right\0")) {
            if right >= left {
                w = right - left + 1;
            }
        }
        if let (Some(top), Some(bottom)) = (get_i32(b"crop-top\0"), get_i32(b"crop-bottom\0")) {
            if bottom >= top {
                h = bottom - top + 1;
            }
        }
        unsafe { AMediaFormat_delete(fmt) };

        if w > 0 && h > 0 {
            self.out_w = w as usize;
            self.out_h = h as usize;
            self.out_stride = stride as usize;
            self.out_slice_height = slice_h as usize;
            direct_render::notify_current_size(w, h);
            log::info!(
                "android AMediaCodec output format: {}x{}, stride={}, slice_h={}, cf={}",
                self.out_w,
                self.out_h,
                self.out_stride,
                self.out_slice_height,
                self.out_color_format
            );
        }
    }

    fn copy_output_buffer(
        &self,
        idx: usize,
        info: &AMediaCodecBufferInfo,
        rgb: &mut ImageRgb,
    ) -> bool {
        if info.size <= 0 || info.offset < 0 || self.out_w == 0 || self.out_h == 0 {
            return false;
        }
        let mut out_cap = 0usize;
        let ptr = unsafe { AMediaCodec_getOutputBuffer(self.codec, idx, &mut out_cap) };
        if ptr.is_null() {
            return false;
        }
        let offset = info.offset as usize;
        let size = info.size as usize;
        let Some(end) = offset.checked_add(size) else {
            return false;
        };
        if end > out_cap {
            return false;
        }
        let slice = unsafe { std::slice::from_raw_parts(ptr.add(offset), size) };
        let w = self.out_w;
        let h = self.out_h;
        let stride = self.out_stride.max(w);
        let slice_h = self.out_slice_height.max(h);
        let y_plane_bytes = stride.saturating_mul(slice_h);
        if slice.len() < y_plane_bytes {
            return false;
        }

        let dst_stride = w * 4;
        rgb.w = w;
        rgb.h = h;
        rgb.raw.resize(dst_stride * h, 0);

        let y_ptr = slice.as_ptr();
        let rc = if self.out_color_format == COLOR_FORMAT_YUV420_PLANAR {
            let uv_stride = stride / 2;
            let uv_bytes = uv_stride.saturating_mul(slice_h / 2);
            if slice.len() < y_plane_bytes + uv_bytes * 2 {
                return false;
            }
            let u_ptr = unsafe { y_ptr.add(y_plane_bytes) };
            let v_ptr = unsafe { u_ptr.add(uv_bytes) };
            unsafe {
                match rgb.fmt() {
                    ImageFormat::ARGB => I420ToARGB(
                        y_ptr,
                        stride as c_int,
                        u_ptr,
                        uv_stride as c_int,
                        v_ptr,
                        uv_stride as c_int,
                        rgb.raw.as_mut_ptr(),
                        dst_stride as c_int,
                        w as c_int,
                        h as c_int,
                    ),
                    ImageFormat::ABGR => I420ToABGR(
                        y_ptr,
                        stride as c_int,
                        u_ptr,
                        uv_stride as c_int,
                        v_ptr,
                        uv_stride as c_int,
                        rgb.raw.as_mut_ptr(),
                        dst_stride as c_int,
                        w as c_int,
                        h as c_int,
                    ),
                    _ => return false,
                }
            }
        } else {
            let uv_bytes = stride.saturating_mul(slice_h / 2);
            if slice.len() < y_plane_bytes + uv_bytes {
                return false;
            }
            let uv_ptr = unsafe { y_ptr.add(y_plane_bytes) };
            unsafe {
                match rgb.fmt() {
                    ImageFormat::ARGB => NV12ToARGB(
                        y_ptr,
                        stride as c_int,
                        uv_ptr,
                        stride as c_int,
                        rgb.raw.as_mut_ptr(),
                        dst_stride as c_int,
                        w as c_int,
                        h as c_int,
                    ),
                    ImageFormat::ABGR => NV12ToABGR(
                        y_ptr,
                        stride as c_int,
                        uv_ptr,
                        stride as c_int,
                        rgb.raw.as_mut_ptr(),
                        dst_stride as c_int,
                        w as c_int,
                        h as c_int,
                    ),
                    _ => return false,
                }
            }
        };
        rc == 0
    }
}
