import onnx,sys,pathlib
from onnx.utils import extract_model
d=pathlib.Path(sys.argv[1] if len(sys.argv)>1 else 'models')
for name,ins,out in [('Vision',['pixel_values'],'image_embeds'),('Text',['input_ids','attention_mask'],'text_embeds')]:
    extract_model(str(d/'model_quantized.onnx'),str(d/(name+'.onnx')),ins,[out],infer_shapes=False)
    print(name, (d/(name+'.onnx')).stat().st_size)
