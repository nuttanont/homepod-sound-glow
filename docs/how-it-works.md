# Sound Glow.app ทำงานอย่างไร

ไฟ Sound Glow ของ HomePod ใช้สีหลักของ **ภาพปกเพลง** ที่ส่งมากับเสียง
แอปนี้จึงเป็นผู้ส่งเสียงไป HomePod เอง และแนบภาพปกที่สร้างจากชุดสีที่คุณเลือก

## 1. เส้นทางของเสียงและสี

```mermaid
flowchart LR
    A["แอปบน Mac<br/>YouTube · Spotify · ทุกแอป"]
    B["Sound Glow.app<br/>ScreenCaptureKit"]
    C["glow_engine.py<br/>pyatv · สร้างภาพปก"]
    D["HomePod mini 2<br/>ไฟ = สีหลักของภาพปก"]
    E["แท็บ Glow<br/>Warm · Cool · Aurora · Candy · Custom"]
    F[("state.json<br/>glow · colors")]

    A -- "เสียงแอป 48 kHz" --> B
    B -- "WAV ทาง stdin" --> C
    C == "AirPlay (RAOP)<br/>เสียง + ชื่อเพลง + ภาพปก" ==> D

    E -. "เขียนเมื่อเปลี่ยนสี" .-> F
    F -. "เช็คทุก 0.3 วินาที" .-> C
    C -. "ส่งภาพปกใหม่ระหว่างเล่น<br/>(SET_PARAMETER)" .-> D

    style D stroke:#b14cff,stroke-width:3px
```

เส้นทึบคือเสียง เส้นประคือสี การเปลี่ยนสีไม่ทำให้เสียงสะดุด
เพราะ engine ส่งภาพปกใหม่ไปใน AirPlay session เดิม

ภาพปกที่ส่งไปเป็นแถบสีแนวตั้งขนาด 600×600 ตามชุดที่เลือก บวกแถบดำอีกหนึ่งแถบ
ซึ่งทำให้เห็นไฟสว่างขึ้นลงชัดขึ้น

| ชุดสี | สีที่ใช้ |
|---|---|
| Warm | `#FF2D2D` `#FF8C00` `#FFD400` + `#000000` |
| Cool | `#1E40FF` `#8A2BE2` `#00B4FF` + `#000000` |
| Aurora | `#00C853` `#00E5C0` `#7CFC00` + `#000000` |
| Candy | `#FF4FA3` `#B14CFF` `#4CC9FF` + `#000000` |
| Custom | 1–5 สีที่เลือกเอง + `#000000` |

## 2. ทำไมต้องเป็นผู้ส่งเสียงเอง

```mermaid
flowchart LR
    S1["Spotify / Apple Music"] -- "เสียง + ภาพปกอัลบั้ม" --> H1["HomePod<br/>✅ ไฟขึ้น (สีปก)"]
    S2["YouTube / YouTube Music"] -- "เสียงอย่างเดียว" --> H2["HomePod<br/>⚫ ไฟไม่ขึ้น"]
    S3["Sound Glow.app<br/>เสียงจากแอปไหนก็ได้บน Mac"] == "เสียง + ภาพปกสีที่เลือก" ==> H3["HomePod<br/>✅ ไฟขึ้น (สีที่เลือก)"]

    style H3 stroke:#b14cff,stroke-width:3px
```

HomePod รับ AirPlay ได้ทีละแหล่ง โปรแกรมอื่นแทรกภาพปกเข้าไปในเพลงที่ iPhone ส่งอยู่ไม่ได้
และถ้าเชื่อมต่อเข้าไปเพื่อส่งแค่สี HomePod จะตัดเพลงจาก iPhone ทิ้ง

## 3. ลำดับการทำงานเมื่อกด Start streaming

```mermaid
sequenceDiagram
    actor U as คุณ
    participant App as Sound Glow.app
    participant Eng as glow_engine.py
    participant HP as HomePod mini 2

    App->>HP: ค้นหาผ่าน Bonjour (_raop._tcp)
    U->>App: กด Start streaming
    App->>Eng: เปิด engine
    Eng->>HP: ต่อ AirPlay (RAOP)
    Eng->>HP: ชื่อเพลง + ภาพปกแถบสี
    Note over HP: ไฟขึ้นเป็นสีของภาพปก
    loop ระหว่างเล่น
        App->>Eng: เสียง WAV ทาง stdin (เงียบ = เติมเสียงเงียบ)
        Eng->>HP: เสียง
    end
    U->>App: เปลี่ยนสีในแท็บ Glow
    App->>Eng: เขียน state.json
    Eng->>HP: ภาพปกใหม่ (เสียงไม่สะดุด)
    U->>App: กด Stop
    App->>Eng: ปิด stdin
    Eng->>HP: ปิด AirPlay session
```

## ข้อจำกัด

- เสียงไปถึง HomePod ช้ากว่าภาพประมาณ 2 วินาที ฟังเพลงได้ปกติ แต่ดูวิดีโอแล้วเสียงจะไม่ตรงปาก
- ถ้าปิด glow แอปจะส่งแค่เสียง ไม่ส่งข้อมูลเพลงและภาพปก การปิดจะมีผลตอนเริ่มเล่นครั้งถัดไป
- ใช้ได้เฉพาะเสียงที่เล่นบน Mac ถ้า iPhone ส่ง AirPlay ไป HomePod ตรงๆ แอปนี้ช่วยไม่ได้
