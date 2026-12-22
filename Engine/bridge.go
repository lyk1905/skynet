package main

import "C"
import (
	"encoding/json"
	"sync"
	"sync/atomic"
	"unsafe"
)

// A generation-specific handle prevents a delayed packet callback from
// accidentally writing into a subsequent tunnel after stop/reconnect.
var engines sync.Map
var generation atomic.Int64

func lookup(id C.longlong) *engine {
	value, _ := engines.Load(id)
	e, _ := value.(*engine)
	return e
}

//export SkyOpen
func SkyOpen(payload *C.char) C.longlong {
	var cfg config
	if json.Unmarshal([]byte(C.GoString(payload)), &cfg) != nil {
		return 0
	}
	e, err := newEngine(cfg)
	if err != nil {
		return 0
	}
	id := C.longlong(generation.Add(1))
	engines.Store(id, e)
	return id
}

//export SkyHealthy
func SkyHealthy(id C.longlong) C.int {
	if e := lookup(id); e != nil && e.healthy() {
		return 1
	}
	return 0
}

//export SkyPush
func SkyPush(id C.longlong, p unsafe.Pointer, n C.int) {
	if e := lookup(id); e != nil && n > 0 && n <= 65535 {
		inject(e.link, C.GoBytes(p, n))
	}
}

//export SkyPull
func SkyPull(id C.longlong, p unsafe.Pointer, capacity C.int) C.int {
	e := lookup(id)
	if e == nil {
		return 0
	}
	b := readIP(e.ctx, e.link)
	if len(b) > int(capacity) {
		return -1
	}
	return C.int(copy(unsafe.Slice((*byte)(p), int(capacity)), b))
}

//export SkyData
func SkyData(id C.longlong) *C.char {
	if e := lookup(id); e != nil {
		return C.CString(string(e.snapshot()))
	}
	return nil
}

//export SkyClose
func SkyClose(id C.longlong) {
	if value, ok := engines.LoadAndDelete(id); ok {
		value.(*engine).close()
	}
}

func main() {}
