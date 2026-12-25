use std::{
    cell::RefCell,
    collections::HashMap,
    os::raw::c_void,
    sync::{
        atomic::{AtomicU64, Ordering},
        Mutex, MutexGuard,
    },
};

extern "C" {
    fn ANativeWindow_acquire(window: *mut c_void);
    fn ANativeWindow_release(window: *mut c_void);
}

static NEXT_GENERATION: AtomicU64 = AtomicU64::new(1);

#[derive(Clone, Copy)]
struct RenderTarget {
    window: *mut c_void,
    generation: u64,
    width: i32,
    height: i32,
}

// ANativeWindow* is reference-counted and thread-safe for acquire/release.
unsafe impl Send for RenderTarget {}

static TARGETS: Mutex<Option<HashMap<(u128, usize), RenderTarget>>> = Mutex::new(None);
static SIZE_CB: Mutex<Option<fn(u128, i32, i32)>> = Mutex::new(None);

thread_local! {
    static CONTEXT: RefCell<Option<(u128, usize)>> = const { RefCell::new(None) };
}

fn targets() -> MutexGuard<'static, Option<HashMap<(u128, usize), RenderTarget>>> {
    TARGETS.lock().unwrap_or_else(|e| e.into_inner())
}

pub fn set_size_callback(cb: Option<fn(u128, i32, i32)>) {
    *SIZE_CB.lock().unwrap_or_else(|e| e.into_inner()) = cb;
}

pub fn register(
    session: u128,
    display: usize,
    window_ptr: u64,
    width: i32,
    height: i32,
) -> u64 {
    let window = window_ptr as *mut c_void;
    if !window.is_null() {
        unsafe { ANativeWindow_acquire(window) };
    }
    let generation = NEXT_GENERATION.fetch_add(1, Ordering::Relaxed);
    let prev = targets().get_or_insert_with(HashMap::new).insert(
        (session, display),
        RenderTarget {
            window,
            generation,
            width,
            height,
        },
    );
    if let Some(old) = prev {
        if !old.window.is_null() {
            unsafe { ANativeWindow_release(old.window) };
        }
    }
    generation
}

pub fn unregister(session: u128) {
    let mut removed = Vec::new();
    if let Some(map) = targets().as_mut() {
        map.retain(|(id, _), target| {
            if *id == session {
                if !target.window.is_null() {
                    removed.push(target.window);
                }
                false
            } else {
                true
            }
        });
    }
    for window in removed {
        unsafe { ANativeWindow_release(window) };
    }
}

pub struct ContextGuard(Option<(u128, usize)>);

impl Drop for ContextGuard {
    fn drop(&mut self) {
        CONTEXT.with(|context| *context.borrow_mut() = self.0.take());
    }
}

pub fn enter(session: u128, display: usize) -> ContextGuard {
    ContextGuard(CONTEXT.with(|context| context.borrow_mut().replace((session, display))))
}

pub fn acquire_current_surface() -> Option<(*mut c_void, u64)> {
    CONTEXT.with(|context| {
        let (session, display) = context.borrow().as_ref().copied()?;
        let guard = targets();
        let target = guard.as_ref()?.get(&(session, display))?;
        if target.window.is_null() {
            return None;
        }
        unsafe { ANativeWindow_acquire(target.window) };
        Some((target.window, target.generation))
    })
}

pub fn current_generation() -> Option<u64> {
    CONTEXT.with(|context| {
        let (session, display) = context.borrow().as_ref().copied()?;
        targets()
            .as_ref()
            .and_then(|map| map.get(&(session, display)).map(|t| t.generation))
    })
}

pub fn current_size() -> (i32, i32) {
    CONTEXT.with(|context| {
        let Some((session, display)) = context.borrow().as_ref().copied() else {
            return (1920, 1080);
        };
        targets()
            .as_ref()
            .and_then(|map| map.get(&(session, display)).map(|t| (t.width, t.height)))
            .unwrap_or((1920, 1080))
    })
}

pub fn notify_current_size(width: i32, height: i32) {
    if width <= 0 || height <= 0 {
        return;
    }
    let session = CONTEXT.with(|context| context.borrow().as_ref().map(|(s, _)| *s));
    let Some(session) = session else {
        return;
    };
    let cb = *SIZE_CB.lock().unwrap_or_else(|e| e.into_inner());
    if let Some(cb) = cb {
        cb(session, width, height);
    }
}
