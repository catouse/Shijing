#include "Inference.h"
#include "onnxruntime_c_api.h"
#include <stdio.h>
struct SJModel {
    const OrtApi *a;
    OrtEnv *env;
    OrtSession *images, *text;
    OrtMemoryInfo *cpu;
    float pixels[3*224*224];
};
#define CHECK(expr) do { OrtStatus *st = (expr); if(st){snprintf(error,512,"%s",a->GetErrorMessage(st));a->ReleaseStatus(st);goto fail;} } while(0)

void sj_close(SJModel *s) {
    if (!s) return;
    const OrtApi *a = s->a;
    if (a) {
        a->ReleaseSession(s->text);
        a->ReleaseSession(s->images);
        a->ReleaseMemoryInfo(s->cpu);
        a->ReleaseEnv(s->env);
    }
    free(s);
}
SJModel *sj_open(const char *images, const char *text, char *error) {
    const OrtApi *a = OrtGetApiBase()->GetApi(ORT_API_VERSION);
    SJModel *s = calloc(1,sizeof(SJModel));
    if(!s || !a) {free(s);snprintf(error,512,"ONNX Runtime 初始化失败");return NULL;}
    s->a = a;
    OrtSessionOptions *opt = NULL;
    CHECK(a->CreateEnv(ORT_LOGGING_LEVEL_ERROR,"Shijing",&s->env));
    CHECK(a->CreateCpuMemoryInfo(OrtArenaAllocator,OrtMemTypeDefault,&s->cpu));
    CHECK(a->CreateSessionOptions(&opt));
    CHECK(a->SetIntraOpNumThreads(opt,6));
    CHECK(a->AddSessionConfigEntry(opt,"session.intra_op.allow_spinning","0"));
    CHECK(a->SetSessionGraphOptimizationLevel(opt,ORT_ENABLE_ALL));
    CHECK(a->CreateSession(s->env,images,opt,&s->images));
    CHECK(a->SetIntraOpNumThreads(opt,4));
    CHECK(a->CreateSession(s->env,text,opt,&s->text));
    a->ReleaseSessionOptions(opt);
    return s;
fail:
    a->ReleaseSessionOptions(opt);
    sj_close(s);
    return NULL;
}
static int run(SJModel *s, const int64_t *tokens, int n, float *out, char *error) {
    const OrtApi *a = s->a;
    OrtValue *in[2] = {NULL,NULL}, *res = NULL;
    int ok = 0;
    const int64_t imageShape[] = {1,3,224,224}, textShape[] = {1,n}, outputShape[] = {1,512};
    int64_t mask[52];
    const char *names[] = {tokens ? "input_ids" : "pixel_values", "attention_mask"};
    const char *target = tokens ? "text_embeds" : "image_embeds";
    if (tokens) {
        if(n <= 0 || n>52) {snprintf(error,512,"分镜描述长度无效");return 0;}
        for(int i=0;i<n;i++) mask[i]=1;
        CHECK(a->CreateTensorWithDataAsOrtValue(s->cpu,(void*)tokens,n*8,textShape,2,ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64,&in[0]));
        CHECK(a->CreateTensorWithDataAsOrtValue(s->cpu,mask,n*8,textShape,2,ONNX_TENSOR_ELEMENT_DATA_TYPE_INT64,&in[1]));
    } else {
        CHECK(a->CreateTensorWithDataAsOrtValue(s->cpu,s->pixels,sizeof(s->pixels),imageShape,4,ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,&in[0]));
    }
    CHECK(a->CreateTensorWithDataAsOrtValue(s->cpu,out,512*sizeof(float),outputShape,2,ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT,&res));
    CHECK(a->Run(tokens?s->text:s->images,NULL,names,(const OrtValue *const *)in,tokens?2:1,&target,1,&res));
    ok = 1;
fail:
    a->ReleaseValue(res);
    a->ReleaseValue(in[0]);
    a->ReleaseValue(in[1]);
    return ok;
}
int sj_image(SJModel *s, const uint8_t *rgba, float *out, char *error) {
    static const float mean[]={0.48145466f,0.45782750f,0.40821073f};
    static const float deviation[]={0.26862954f,0.26130258f,0.27577711f};
    for(int c=0;c<3;c++)
        for(int i=0;i<224*224;i++)
            s->pixels[c*224*224+i]=(rgba[4*i+c]/255.0f-mean[c])/deviation[c];
    return run(s,NULL,0,out,error);
}
int sj_text(SJModel *s, const int64_t *tokens, int count, float *out, char *error) {
    return run(s,tokens,count,out,error);
}
