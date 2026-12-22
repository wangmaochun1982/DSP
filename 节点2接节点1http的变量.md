节点1：HTTP节点
http://10.2.1.31:30080/ipaas/public/API_lSWrC            
POST
{}

节点2：SHELL


以下是SHELL脚本：

# 引用上游响应体
RESPONSE="${HTTP_POST_API.response}"

# 验证是否包含预期内容
if echo "$RESPONSE" | grep -q "success"; then
    echo "验证通过，响应内容为：$RESPONSE"
else
    echo "验证失败，响应内容为：$RESPONSE"
    exit 1
fi



在下游 Shell 节点的【自定义参数】中，添加一个变量：

参数名：HTTP_POST_API.response（必须与上游任务名 + .response 完全一致，大小写敏感）

方向：选择 IN

类型：VARCHAR

值：留空即可

配置完成后重新运行。DolphinScheduler 会把上游 HTTP 节点的 response 输出注入到这个 IN 变量中，脚本里的 ${HTTP_POST_API.response} 就能被正常替换为实际响应内容。
