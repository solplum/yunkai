package com.zhuolin.yunkai.ui.settings

import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.zhuolin.yunkai.service.llm.ModelProtocol
import com.zhuolin.yunkai.ui.theme.TextFaint
import com.zhuolin.yunkai.ui.theme.TextMuted

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ModelConfigCard(vm: SettingsViewModel) {
    val context = LocalContext.current
    var modelMenuExpanded by remember { mutableStateOf(false) }

    GlassCard {
        Text("API 配置", fontSize = 16.sp, color = TextMuted)
        FieldLabel("接口协议")
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.Center,
        ) {
            ProtocolOption(ModelProtocol.AUTO.wire, "自动", vm)
            ProtocolOption(ModelProtocol.OPENAI.wire, "OpenAI", vm)
            ProtocolOption(ModelProtocol.ANTHROPIC.wire, "Anthropic", vm)
            ProtocolOption(ModelProtocol.GEMINI.wire, "Gemini", vm)
        }
        FieldLabel("API 地址")
        OutlinedTextField(
            value = vm.baseUrl.value,
            onValueChange = { vm.baseUrl.value = it },
            placeholder = { Text("https://api.deepseek.com/v1") },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            shape = RoundedCornerShape(12.dp),
        )
        FieldLabel("API 密钥")
        OutlinedTextField(
            value = vm.apiKey.value,
            onValueChange = { vm.apiKey.value = it },
            placeholder = { Text("sk-...") },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            shape = RoundedCornerShape(12.dp),
            visualTransformation = PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        )
        FieldLabel("主模型名")
        Row(verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = vm.model.value,
                onValueChange = { vm.model.value = it },
                placeholder = { Text("如 glm-4.7 / deepseek-chat / claude-sonnet-4") },
                modifier = Modifier.weight(1f),
                singleLine = true,
                shape = RoundedCornerShape(12.dp),
            )
            Spacer(Modifier.width(10.dp))
            if (vm.fetchingModels.value) {
                CircularProgressIndicator(modifier = Modifier.height(22.dp).width(22.dp))
            } else {
                Button(onClick = {
                    vm.fetchModels { count, err ->
                        Toast.makeText(
                            context,
                            err ?: "获取到 ${count} 个模型，请在下拉中选择",
                            Toast.LENGTH_SHORT,
                        ).show()
                        if (err == null && count > 0) modelMenuExpanded = true
                    }
                }) { Text("获取模型列表") }
            }
        }
        if (vm.modelOptions.value.isNotEmpty()) {
            Box {
                Button(onClick = { modelMenuExpanded = true }) {
                    Text(if (vm.model.value.isEmpty()) "选择模型" else vm.model.value)
                }
                DropdownMenu(expanded = modelMenuExpanded, onDismissRequest = { modelMenuExpanded = false }) {
                    for (id in vm.modelOptions.value) {
                        DropdownMenuItem(text = { Text(id) }, onClick = {
                            vm.model.value = id
                            modelMenuExpanded = false
                        })
                    }
                }
            }
        }
        FieldLabel("视觉模型（可选，看图/读屏优先）")
        OutlinedTextField(
            value = vm.visionModel.value,
            onValueChange = { vm.visionModel.value = it },
            placeholder = { Text("留空则复用主模型") },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            shape = RoundedCornerShape(12.dp),
        )
        FieldLabel("轻量模型（可选，摘要/技能蒸馏）")
        OutlinedTextField(
            value = vm.lightModel.value,
            onValueChange = { vm.lightModel.value = it },
            placeholder = { Text("留空则复用主模型") },
            modifier = Modifier.fillMaxWidth(),
            singleLine = true,
            shape = RoundedCornerShape(12.dp),
        )
        Text("自动模式按地址识别 OpenAI / Anthropic / Gemini 原生接口；也可手动指定协议与分角色模型。", fontSize = 11.sp, color = TextFaint)
    }
}

@Composable
private fun ProtocolOption(value: String, label: String, vm: SettingsViewModel) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        modifier = Modifier.clickable { vm.apiProtocol.value = value },
    ) {
        RadioButton(selected = vm.apiProtocol.value == value, onClick = { vm.apiProtocol.value = value })
        Text(label, fontSize = 13.sp, maxLines = 1, softWrap = false)
    }
}
