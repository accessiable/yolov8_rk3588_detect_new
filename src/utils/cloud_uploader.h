#ifndef CLOUD_UPLOADER_H
#define CLOUD_UPLOADER_H

#include <string>

// 初始化云端上传模块。
// 可以通过环境变量设置上传地址和密钥（CLOUD_ENDPOINT, CLOUD_API_KEY），
// 也可以在将来扩展为读取配置文件。
// 返回 true 表示初始化成功，false 表示缺少必要配置或初始化失败。
bool initCloudUploader();

// 上传当前检测到的人数到云端。
// 模块内部会构造一个简单的 HTTP POST 请求，将 JSON 数据发送到
// 已配置的 endpoint。返回 true 表示请求成功。
bool uploadPersonCount(int count);

#endif // CLOUD_UPLOADER_H
