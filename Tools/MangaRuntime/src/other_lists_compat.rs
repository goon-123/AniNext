//! Calls that extensions of other lists than Keiyoushi's make and that were
//! missing: environment variables (E-Hentai asks whether it runs on a build
//! server), `ThreadLocal`'s constructor and `remove`, OkHttp's cache times with
//! a `TimeUnit`, `JsonBuilder.coerceInputValues`, JSON as a `StringFormat`,
//! `TimeUnit.sleep`, a source's default version, a client's call timeout and
//! the type an Injekt reference names in its class's annotations.
use std::sync::{Arc, OnceLock};

use dexvm::vm::error::JvmError;
use dexvm::vm::object::Native;
use dexvm::vm::{NatErr, NativeEntry, NativeFn, Vm};
use dexvm::JValue;

use super::kotlin_collection_compat::{charge, invoke};

type R = Result<JValue, NatErr>;
const SYSTEM: &str = "Ljava/lang/System;";
const THREAD_LOCAL: &str = "Ljava/lang/ThreadLocal;";
const CACHE: &str = "Lokhttp3/CacheControl$Builder;";
const TYPE: &str = "Luy/kohesive/injekt/api/TypeReference;";
const FORMAT: &str = "Lkotlinx/serialization/StringFormat;";

fn npe(vm: &mut Vm) -> NatErr {
    NatErr::Throw(vm.err_npe())
}

/// An extension has no environment: every name is unset, as for an app on a
/// phone. Nothing about the device is read.
fn getenv(vm: &mut Vm, args: &[JValue]) -> R {
    charge(vm, 1)?;
    if args[0].is_null_ref() {
        return Err(npe(vm));
    }
    Ok(JValue::Null)
}

/// Empty until something is set. Without it the value had no place to live.
fn thread_local_clear(vm: &mut Vm, args: &[JValue]) -> R {
    charge(vm, 1)?;
    if args[0].is_null_ref() {
        return Err(npe(vm));
    }
    vm.arena.objects[args[0].as_obj() as usize].native = Some(Native::Lazy(JValue::Null));
    Ok(JValue::Null)
}

fn seconds(vm: &mut Vm, args: &[JValue]) -> Result<i64, NatErr> {
    charge(vm, 1)?;
    let amount = args[1].as_int();
    if amount < 0 {
        return Err(NatErr::Throw(vm.err_iae("The time must not be negative")));
    }
    if args[2].is_null_ref() {
        return Err(npe(vm));
    }
    Ok(invoke(
        vm,
        args[2],
        "toSeconds",
        "(J)J",
        vec![JValue::Long(i64::from(amount))],
    )?
    .as_long()
    .min(i64::from(i32::MAX)))
}
fn max_age(vm: &mut Vm, args: &[JValue]) -> R {
    let value = seconds(vm, args)?;
    match &mut vm.arena.objects[args[0].as_obj() as usize].native {
        Some(Native::CacheControlBuilder { max_age, .. }) => *max_age = value,
        _ => return Err(npe(vm)),
    }
    Ok(args[0])
}
fn max_stale(vm: &mut Vm, args: &[JValue]) -> R {
    let value = seconds(vm, args)?;
    match &mut vm.arena.objects[args[0].as_obj() as usize].native {
        Some(Native::CacheControlBuilder { max_stale, .. }) => *max_stale = value,
        _ => return Err(npe(vm)),
    }
    Ok(args[0])
}
/// Like the builder's other switches: the decoder is lenient by itself.
fn accepted(_: &mut Vm, _: &[JValue]) -> R {
    Ok(JValue::Null)
}

/// Waits like `Thread.sleep`, within the same limits.
fn sleep(vm: &mut Vm, args: &[JValue]) -> R {
    let millis = invoke(vm, args[0], "toMillis", "(J)J", vec![args[1]])?;
    if millis.as_long() > 0 {
        vm.invoke_static("Ljava/lang/Thread;", "sleep", "(J)V", vec![millis])
            .map_err(|error| match error {
                JvmError::Uncaught(object) => NatErr::Throw(object),
                other => NatErr::Fatal(other),
            })?;
    }
    Ok(JValue::Null)
}
fn first_version(_: &mut Vm, _: &[JValue]) -> R {
    Ok(JValue::Int(1))
}
/// OkHttp's default: a call has no limit of its own.
fn no_timeout(_: &mut Vm, _: &[JValue]) -> R {
    Ok(JValue::Int(0))
}

/// The `dalvik.annotation.Signature` of a class: `Base<Lsome/Type;>;`.
/// dexvm looks for it in the wrong table, and only finds the types it can
/// tell from the code around a call.
fn signature(data: &[u8], strings: &[Arc<str>], types: &[u32], class: usize) -> Option<String> {
    fn u32_at(data: &[u8], at: usize) -> Option<usize> {
        let bytes = data.get(at..at.checked_add(4)?)?;
        Some(u32::from_le_bytes(bytes.try_into().ok()?) as usize)
    }
    fn uleb(data: &[u8], at: &mut usize) -> Option<usize> {
        let mut value = 0usize;
        for shift in 0..5 {
            let byte = *data.get(*at)?;
            *at += 1;
            value |= usize::from(byte & 0x7f) << (shift * 7);
            if byte & 0x80 == 0 {
                return Some(value);
            }
        }
        None
    }
    let directory = u32_at(data, u32_at(data, 0x64)? + class * 32 + 20)?;
    let set = if directory == 0 {
        0
    } else {
        u32_at(data, directory)?
    };
    if set == 0 {
        return None;
    }
    for index in 0..u32_at(data, set)?.min(64) {
        // An annotation: who can see it, its type, its named values.
        let mut at = u32_at(data, set + 4 + index * 4)? + 1;
        let kind = *types.get(uleb(data, &mut at)?)? as usize;
        if strings.get(kind)?.as_ref() != "Ldalvik/annotation/Signature;" {
            continue;
        }
        if uleb(data, &mut at)? != 1 {
            return None;
        }
        uleb(data, &mut at)?;
        if *data.get(at)? != 0x1c {
            return None;
        }
        at += 1;
        let mut text = String::new();
        for _ in 0..uleb(data, &mut at)?.min(256) {
            let header = *data.get(at)?;
            if header & 0x1f != 0x17 {
                return None;
            }
            let size = usize::from(header >> 5) + 1;
            let bytes = data.get(at + 1..at + 1 + size)?;
            let string = bytes
                .iter()
                .rev()
                .fold(0usize, |value, byte| value << 8 | usize::from(*byte));
            text.push_str(strings.get(string)?);
            at += 1 + size;
        }
        return Some(text);
    }
    None
}
/// `Base<Ljava/util/Map<Lkey;Lvalue;>;>;` names `Ljava/util/Map;`.
fn named_type(signature: &str) -> Option<String> {
    let (_, inside) = signature.split_once('<')?;
    let end = inside.find(['<', ';'])?;
    let name = &inside[..end];
    (name.starts_with('L') && name.len() > 1).then(|| format!("{name};"))
}
static KNOWN_TYPE: OnceLock<NativeFn> = OnceLock::new();
fn reference_type(vm: &mut Vm, args: &[JValue]) -> R {
    let Some(known) = KNOWN_TYPE.get().copied() else {
        return Err(npe(vm));
    };
    let value = known(vm, args)?;
    if matches!(vm.payload_of(value), Some(Native::Type { .. })) || args[0].is_null_ref() {
        return Ok(value);
    }
    let class = vm.arena.objects[args[0].as_obj() as usize].class;
    let name = vm.str_of(vm.classes[class as usize].descriptor).to_string();
    let found = vm.class_location(&name).and_then(|(dex, class)| {
        let dex = vm.dex_at(dex);
        named_type(&signature(&dex.data, &dex.strings, &dex.types, class)?)
    });
    match found {
        Some(desc) => vm
            .alloc_native("Ljava/lang/reflect/Type;", Native::Type { desc })
            .map_err(NatErr::Fatal),
        None => Ok(value),
    }
}

pub fn install(vm: &mut Vm) -> Result<(), JvmError> {
    let cache = "(ILjava/util/concurrent/TimeUnit;)Lokhttp3/CacheControl$Builder;";
    let calls: [(&'static str, &'static str, &'static str, bool, NativeFn); 13] = [
        (
            SYSTEM,
            "getenv",
            "(Ljava/lang/String;)Ljava/lang/String;",
            false,
            getenv,
        ),
        (THREAD_LOCAL, "<init>", "()V", true, thread_local_clear),
        (THREAD_LOCAL, "remove", "()V", true, thread_local_clear),
        (CACHE, "maxAge", cache, true, max_age),
        (CACHE, "maxStale", cache, true, max_stale),
        (
            "Lkotlinx/serialization/json/JsonBuilder;",
            "setCoerceInputValues",
            "(Z)V",
            true,
            accepted,
        ),
        (
            "Ljava/util/concurrent/TimeUnit;",
            "sleep",
            "(J)V",
            true,
            sleep,
        ),
        (
            "Leu/kanade/tachiyomi/source/online/HttpSource;",
            "getVersionId",
            "()I",
            true,
            first_version,
        ),
        (
            "Lokhttp3/OkHttpClient;",
            "callTimeoutMillis",
            "()I",
            true,
            no_timeout,
        ),
        (
            TYPE,
            "getType",
            "()Ljava/lang/reflect/Type;",
            true,
            super::abstract_function,
        ),
        // `Json` has these itself; the interface only has to name them.
        (
            FORMAT,
            "getSerializersModule",
            "()Lkotlinx/serialization/modules/SerializersModule;",
            true,
            super::abstract_function,
        ),
        (
            FORMAT,
            "decodeFromString",
            "(Lkotlinx/serialization/DeserializationStrategy;Ljava/lang/String;)Ljava/lang/Object;",
            true,
            super::abstract_function,
        ),
        (
            FORMAT,
            "encodeToString",
            "(Lkotlinx/serialization/SerializationStrategy;Ljava/lang/Object;)Ljava/lang/String;",
            true,
            super::abstract_function,
        ),
    ];
    let reference = "Luy/kohesive/injekt/api/FullTypeReference;";
    let get = (
        vm.intern(reference),
        vm.intern("getType"),
        vm.intern("()Ljava/lang/reflect/Type;"),
    );
    if let Some(current) = vm.natives.get(&get).copied() {
        if current as usize != reference_type as NativeFn as usize {
            let _ = KNOWN_TYPE.set(current);
            vm.register_native(NativeEntry {
                class: reference,
                name: "getType",
                sig: "()Ljava/lang/reflect/Type;",
                instance: true,
                f: reference_type,
            })?;
        }
    }
    for (class, name, sig, instance, f) in calls {
        vm.register_native(NativeEntry {
            class,
            name,
            sig,
            instance,
            f,
        })?;
    }
    for (class, interface) in [
        ("Lkotlinx/serialization/json/Json;", FORMAT),
        ("Lkotlinx/serialization/json/Json$Default;", FORMAT),
        ("Luy/kohesive/injekt/api/FullTypeReference;", TYPE),
        ("Lkotlin/ranges/IntRange;", "Ljava/lang/Iterable;"),
    ] {
        let class = vm.ensure_class_by_desc(class)?;
        let interface = vm.ensure_class_by_desc(interface)?;
        if !vm.classes[class as usize].interfaces.contains(&interface) {
            vm.classes[class as usize].interfaces.push(interface);
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn vm() -> Vm {
        let mut vm = Vm::new(vec![], Box::new(std::io::sink())).unwrap();
        super::super::time_unit_compat::install(&mut vm).unwrap();
        install(&mut vm).unwrap();
        vm
    }
    fn unit(vm: &mut Vm, name: &str) -> JValue {
        let name = vm.alloc_string(name);
        vm.invoke_static(
            "Ljava/util/concurrent/TimeUnit;",
            "valueOf",
            "(Ljava/lang/String;)Ljava/util/concurrent/TimeUnit;",
            vec![name],
        )
        .unwrap()
    }

    #[test]
    fn a_reference_names_its_type() {
        let strings: Vec<Arc<str>> = [
            "value",
            "Ldalvik/annotation/Signature;",
            "Luy/kohesive/injekt/api/FullTypeReference<",
            "Lkotlinx/serialization/json/Json;",
            ">;",
        ]
        .map(Arc::from)
        .to_vec();
        // One class at 0x70, its annotations after it.
        let mut dex = vec![0u8; 0xa0];
        let put = |dex: &mut Vec<u8>, at: usize, value: u32| {
            dex[at..at + 4].copy_from_slice(&value.to_le_bytes());
        };
        put(&mut dex, 0x64, 0x70);
        put(&mut dex, 0x70 + 20, 0x90);
        put(&mut dex, 0x90, 0x94);
        put(&mut dex, 0x94, 1);
        put(&mut dex, 0x98, 0x9c);
        dex.truncate(0x9c);
        dex.extend([2, 0, 1, 0, 0x1c, 3, 0x17, 2, 0x37, 3, 0, 0x17, 4]);
        let text = signature(&dex, &strings, &[1], 0).unwrap();
        assert_eq!(
            named_type(&text).as_deref(),
            Some("Lkotlinx/serialization/json/Json;")
        );
        assert_eq!(
            named_type("LBase<Ljava/util/Map<LKey;LValue;>;>;").as_deref(),
            Some("Ljava/util/Map;")
        );
        assert_eq!(named_type("LBase<TT;>;"), None);
        for end in 0..dex.len() {
            assert!(signature(&dex[..end], &strings, &[1], 0).is_none());
        }
        put(&mut dex, 0x70 + 20, 0);
        assert!(signature(&dex, &strings, &[1], 0).is_none());
    }

    #[test]
    fn the_environment_is_empty() {
        std::env::set_var("ANINEXT_OWNED_VARIABLE", "private");
        let mut vm = vm();
        for name in ["CI", "HOME", "ANINEXT_OWNED_VARIABLE"] {
            let key = vm.alloc_string(name);
            let value = vm
                .invoke_static(
                    SYSTEM,
                    "getenv",
                    "(Ljava/lang/String;)Ljava/lang/String;",
                    vec![key],
                )
                .unwrap();
            assert!(value.is_null_ref(), "{name}");
        }
    }

    #[test]
    fn a_thread_local_keeps_and_forgets_its_value() {
        let mut vm = vm();
        let local = vm.alloc_native(THREAD_LOCAL, Native::Opaque).unwrap();
        vm.invoke_virtual(local, "<init>", "()V").unwrap();
        let get = |vm: &mut Vm| {
            vm.invoke_virtual(local, "get", "()Ljava/lang/Object;")
                .unwrap()
        };
        assert!(get(&mut vm).is_null_ref());
        let value = vm.alloc_string("kept");
        vm.invoke_virtual_args(local, "set", "(Ljava/lang/Object;)V", vec![value])
            .unwrap();
        let kept = get(&mut vm);
        assert_eq!(vm.str_of_jvalue(kept).as_deref(), Some("kept"));
        vm.invoke_virtual(local, "remove", "()V").unwrap();
        assert!(get(&mut vm).is_null_ref());
    }

    #[test]
    fn cache_times_take_their_unit() {
        let mut vm = vm();
        let builder = vm
            .alloc_native(
                CACHE,
                Native::CacheControlBuilder {
                    max_age: -1,
                    no_cache: false,
                    no_store: false,
                    max_stale: -1,
                },
            )
            .unwrap();
        let sig = "(ILjava/util/concurrent/TimeUnit;)Lokhttp3/CacheControl$Builder;";
        let (hours, millis) = (unit(&mut vm, "HOURS"), unit(&mut vm, "MILLISECONDS"));
        for (name, amount, unit) in [("maxAge", 2, hours), ("maxStale", 2500, millis)] {
            vm.invoke_virtual_args(builder, name, sig, vec![JValue::Int(amount), unit])
                .unwrap();
        }
        assert!(matches!(
            vm.payload_of(builder),
            Some(Native::CacheControlBuilder {
                max_age: 7200,
                max_stale: 2,
                ..
            })
        ));
        assert!(vm
            .invoke_virtual_args(builder, "maxAge", sig, vec![JValue::Int(-1), hours])
            .is_err());
    }
}
