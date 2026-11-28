const service = new Module.BlockingService({cacheSize: 0});
const models = new Map();
const settings = `beam-size: 1
normalize: 1.0
word-penalty: 0
cpu-threads: 0
gemm-precision: int8shiftAlphaAll
skip-cost: true
alignment: soft
quiet: true
quiet-translation: true
max-length-break: 128
mini-batch-words: 256
workspace: 64
max-length-factor: 2.0`;

function readAligned(name, alignment) {
    const bytes = new Uint8Array(readAsset(name));
    const memory = new Module.AlignedMemory(bytes.length, alignment);
    memory.getByteArrayView().set(bytes);
    return memory;
}

function loadModel(pair) {
    if (models.has(pair)) return models.get(pair);
    const modelBytes = readAligned(`model.${pair}.intgemm.alphas.bin`, 256);
    const shortlist = readAligned(`lex.50.50.${pair}.s2t.bin`, 64);
    const names = pair === 'enzh' ? ['srcvocab.enzh.spm', 'trgvocab.enzh.spm'] : ['vocab.zhen.spm'];
    const vocabs = new Module.AlignedMemoryList();
    const allocations = names.map(name => readAligned(name, 64));
    for (const vocab of allocations) vocabs.push_back(vocab);
    try {
        const model = new Module.TranslationModel(settings, modelBytes, shortlist, vocabs, null);
        models.set(pair, model);
        return model;
    } finally {
        // The constructor consumes the buffers. Release their moved-from handles.
        for (const item of allocations) item.delete();
        vocabs.delete();
        shortlist.delete();
        modelBytes.delete();
    }
}

function translateText(text, pair) {
    const model = loadModel(pair);
    const inputs = new Module.VectorString();
    const options = new Module.VectorResponseOptions();
    inputs.push_back(text);
    options.push_back({alignment: false, html: false, qualityScores: false});
    let responses, response;
    try {
        responses = service.translate(model, inputs, options);
        response = responses.get(0);
        return response.getTranslatedText();
    } finally {
        if (response) response.delete();
        if (responses) responses.delete();
        options.delete();
        inputs.delete();
    }
}
