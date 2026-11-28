const console = {log() {}, warn() {}, error() {}};
const performance = { now: () => Date.now() };
const crypto = {getRandomValues(bytes) {
    for (let i = 0; i < bytes.length; i++) bytes[i] = randomByte();
    return bytes;
}};
const fallback = {
    int8_prepare_a: 'int8PrepareAFallback',
    int8_prepare_b: 'int8PrepareBFallback',
    int8_prepare_b_from_transposed: 'int8PrepareBFromTransposedFallback',
    int8_prepare_b_from_quantized_transposed: 'int8PrepareBFromQuantizedTransposedFallback',
    int8_prepare_bias: 'int8PrepareBiasFallback',
    int8_multiply_and_add_bias: 'int8MultiplyAndAddBiasFallback',
    int8_select_columns_of_b: 'int8SelectColumnsOfBFallback'
};
var Module = {
    instantiateWasm(imports, accept) {
        imports.wasm_gemm = Object.fromEntries(Object.entries(fallback).map(
            ([key, fn]) => [key, (...args) => Module.asm[fn](...args)]
        ));
        const compiled = new WebAssembly.Module(readAsset('bergamot-translator-worker.wasm'));
        const instance = new WebAssembly.Instance(compiled, imports);
        accept(instance);
        return instance.exports;
    }
};
