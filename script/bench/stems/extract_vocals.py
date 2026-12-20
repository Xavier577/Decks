"""Local, noncommercial experiment. See the model credits in README.md."""
import hashlib
import sys
from pathlib import Path

import onnx
from onnx import TensorProto, helper, utils

EXPECTED = "0a49388dd2a47986ab9a161c8764c22853b4d601c188ac052eb530f076d513c7"


def extract(source: Path, destination: Path) -> None:
    data = source.read_bytes()
    if hashlib.sha256(data).hexdigest() != EXPECTED:
        raise ValueError("Expected the unmodified StemgenRT v0.7 independent model")
    model = onnx.load_from_string(data)
    graph = model.graph
    join = next(n for n in graph.node if "separated_chunk" in n.output)
    if join.op_type != "Concat" or not join.input[2].startswith("/vocals/"):
        raise ValueError("Unexpected stem order")

    # Preserve the exact trained vocal estimator and only its four state pairs.
    graph.output.append(helper.make_tensor_value_info(
        join.input[2], TensorProto.FLOAT, [1, 1, 2, 128]))
    states = [x.name for x in graph.input if x.name.startswith("vocals_")]
    result = utils.Extractor(model).extract_model(
        ["audio_chunk", *states],
        [join.input[2], *["next_" + name for name in states]])
    onnx.checker.check_model(result)
    with destination.open("xb") as out:
        onnx.save(result, out)
    print("Saved local vocal estimator", destination, destination.stat().st_size, "bytes")


if __name__ == "__main__":
    extract(Path(sys.argv[1]), Path(sys.argv[2]))
