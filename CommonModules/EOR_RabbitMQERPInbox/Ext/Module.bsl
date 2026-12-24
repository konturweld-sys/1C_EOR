#Область ПрограммныйИнтерфейс

// ERP → EOR: регистрация локального ERP-объекта для уже существующей EntityId.
// Контракт: ERPSourceObjectRegistrationRequested, SchemaVersion=1.0.
// Привязка и журнал идемпотентности фиксируются ядром одной транзакцией.
Функция ОбработатьСобытиеRabbitMQ(ТелоСообщенияJSON, КодИнформационнойСистемыERP) Экспорт

    Результат = Новый Структура("Успех,КодОшибки,EntityId,Повтор", Ложь, "", "", Ложь);

    Если ТипЗнч(ТелоСообщенияJSON) <> Тип("Строка")
        Или ПустаяСтрока(ТелоСообщенияJSON)
        Или ТипЗнч(КодИнформационнойСистемыERP) <> Тип("Строка")
        Или ПустаяСтрока(КодИнформационнойСистемыERP) Тогда
        Результат.КодОшибки = "INVALID_ARGUMENT";
        Возврат Результат;
    КонецЕсли;

    Попытка
        ЧтениеJSON = Новый ЧтениеJSON;
        ЧтениеJSON.УстановитьСтроку(ТелоСообщенияJSON);
        Envelope = ПрочитатьJSON(ЧтениеJSON);
        ЧтениеJSON.Закрыть();
    Исключение
        Результат.КодОшибки = "INVALID_JSON";
        Возврат Результат;
    КонецПопытки;

    Если ТипЗнч(Envelope) <> Тип("Структура") Тогда
        Результат.КодОшибки = "INVALID_ENVELOPE";
        Возврат Результат;
    КонецЕсли;

    MessageId = "";
    CreatedAtUtc = "";
    EventTimestampUtc = "";
    SourceSystemInstance = "";
    SourceObjectId = "";
    EntityType = "";
    EventType = "";
    EntityVersion = 0;
    SchemaVersion = "";
    CorrelationId = "";
    CausationId = "";
    Payload = Неопределено;

    Если Не Envelope.Свойство("MessageId", MessageId)
        Или Не Envelope.Свойство("CreatedAtUtc", CreatedAtUtc)
        Или Не Envelope.Свойство("EventTimestampUtc", EventTimestampUtc)
        Или Не Envelope.Свойство("SourceSystemInstance", SourceSystemInstance)
        Или Не Envelope.Свойство("SourceObjectId", SourceObjectId)
        Или Не Envelope.Свойство("EntityType", EntityType)
        Или Не Envelope.Свойство("EventType", EventType)
        Или Не Envelope.Свойство("EntityVersion", EntityVersion)
        Или Не Envelope.Свойство("SchemaVersion", SchemaVersion)
        Или Не Envelope.Свойство("CorrelationId", CorrelationId)
        Или Не Envelope.Свойство("CausationId", CausationId)
        Или Не Envelope.Свойство("Payload", Payload) Тогда
        Результат.КодОшибки = "REQUIRED_FIELD_MISSING";
        Возврат Результат;
    КонецЕсли;

    Если ТипЗнч(MessageId) <> Тип("Строка")
        Или СтрДлина(MessageId) <> 36
        Или ТипЗнч(CreatedAtUtc) <> Тип("Строка")
        Или ПустаяСтрока(CreatedAtUtc)
        Или ТипЗнч(EventTimestampUtc) <> Тип("Строка")
        Или ПустаяСтрока(EventTimestampUtc)
        Или ТипЗнч(SourceSystemInstance) <> Тип("Строка")
        Или ПустаяСтрока(SourceSystemInstance)
        Или СтрДлина(SourceSystemInstance) > 50
        Или ТипЗнч(SourceObjectId) <> Тип("Строка")
        Или ПустаяСтрока(SourceObjectId)
        Или СтрДлина(SourceObjectId) > 100
        Или ТипЗнч(EntityType) <> Тип("Строка")
        Или EntityType <> "Nomenclature"
        Или ТипЗнч(EventType) <> Тип("Строка")
        Или EventType <> "ERPSourceObjectRegistrationRequested"
        Или ТипЗнч(EntityVersion) <> Тип("Число")
        Или EntityVersion < 1
        Или EntityVersion > 9999999999
        Или EntityVersion <> Цел(EntityVersion)
        Или ТипЗнч(SchemaVersion) <> Тип("Строка")
        Или SchemaVersion <> "1.0"
        Или ТипЗнч(CorrelationId) <> Тип("Строка")
        Или ПустаяСтрока(CorrelationId)
        Или СтрДлина(CorrelationId) > 64
        Или ТипЗнч(CausationId) <> Тип("Строка")
        Или ПустаяСтрока(CausationId)
        Или СтрДлина(CausationId) > 64
        Или ТипЗнч(Payload) <> Тип("Структура") Тогда
        Результат.КодОшибки = "INVALID_ENVELOPE_FIELDS";
        Возврат Результат;
    КонецЕсли;

    Попытка
        ПроверенныйMessageId = Новый УникальныйИдентификатор(MessageId);
    Исключение
        Результат.КодОшибки = "INVALID_MESSAGE_ID";
        Возврат Результат;
    КонецПопытки;

    EntityId = "";
    ERPSourceObjectId = "";
    ERPSourceObjectType = "";
    EntityVersionИзPayload = 0;
    InitialSnapshot = Неопределено;

    Если Не Payload.Свойство("EntityId", EntityId)
        Или Не Payload.Свойство("ERPSourceObjectId", ERPSourceObjectId)
        Или Не Payload.Свойство("ERPSourceObjectType", ERPSourceObjectType)
        Или Не Payload.Свойство("EntityVersion", EntityVersionИзPayload)
        Или Не Payload.Свойство("InitialSnapshot", InitialSnapshot)
        Или ТипЗнч(EntityId) <> Тип("Строка")
        Или СтрДлина(EntityId) <> 36
        Или ТипЗнч(ERPSourceObjectId) <> Тип("Строка")
        Или ПустаяСтрока(ERPSourceObjectId)
        Или СтрДлина(ERPSourceObjectId) > 150
        Или ERPSourceObjectId <> SourceObjectId
        Или ТипЗнч(ERPSourceObjectType) <> Тип("Строка")
        Или ERPSourceObjectType <> "Nomenclature"
        Или ТипЗнч(EntityVersionИзPayload) <> Тип("Число")
        Или EntityVersionИзPayload <> EntityVersion
        Или ТипЗнч(InitialSnapshot) <> Тип("Структура") Тогда
        Результат.КодОшибки = "PAYLOAD_MISMATCH";
        Возврат Результат;
    КонецЕсли;

    Попытка
        ПроверенныйEntityId = Новый УникальныйИдентификатор(EntityId);
    Исключение
        Результат.КодОшибки = "INVALID_ENTITY_ID";
        Возврат Результат;
    КонецПопытки;

    // Источник должен быть активным экземпляром именно ERP, а не любой ИС.
    ЗапросЭкземпляра = Новый Запрос;
    ЗапросЭкземпляра.Текст =
    "ВЫБРАТЬ ПЕРВЫЕ 1
    |    Экземпляры.Ссылка КАК Ссылка
    |ИЗ
    |    Справочник.ЭкземплярыСистем КАК Экземпляры
    |        ВНУТРЕННЕЕ СОЕДИНЕНИЕ Справочник.ИнформационныеСистемы КАК Системы
    |        ПО Экземпляры.ИнформационнаяСистема = Системы.Ссылка
    |ГДЕ
    |    Экземпляры.КодЭкземпляра = &КодЭкземпляра
    |    И Экземпляры.Активен = ИСТИНА
    |    И Экземпляры.ПометкаУдаления = ЛОЖЬ
    |    И Системы.Код = &КодERP
    |    И Системы.ПометкаУдаления = ЛОЖЬ";
    ЗапросЭкземпляра.УстановитьПараметр("КодЭкземпляра", SourceSystemInstance);
    ЗапросЭкземпляра.УстановитьПараметр("КодERP", КодИнформационнойСистемыERP);
    ВыборкаЭкземпляра = ЗапросЭкземпляра.Выполнить().Выбрать();
    Если Не ВыборкаЭкземпляра.Следующий() Тогда
        Результат.КодОшибки = "ERP_SOURCE_INSTANCE_NOT_FOUND_OR_INACTIVE";
        Возврат Результат;
    КонецЕсли;
    ЭкземплярERP = ВыборкаЭкземпляра.Ссылка;

    КорпоративнаяСущность = Справочники.КорпоративныеСущности.ПолучитьСсылку(
        ПроверенныйEntityId
    );

    // EntityId должен указывать на существующую сущность нужного типа.
    ЗапросСущности = Новый Запрос;
    ЗапросСущности.Текст =
    "ВЫБРАТЬ ПЕРВЫЕ 1
    |    Сущности.Ссылка КАК Ссылка
    |ИЗ
    |    Справочник.КорпоративныеСущности КАК Сущности
    |        ВНУТРЕННЕЕ СОЕДИНЕНИЕ Справочник.ТипыСущностей КАК Типы
    |        ПО Сущности.ТипСущности = Типы.Ссылка
    |ГДЕ
    |    Сущности.Ссылка = &Сущность
    |    И Сущности.ПометкаУдаления = ЛОЖЬ
    |    И Типы.Код = &КодТипа
    |    И Типы.Активен = ИСТИНА
    |    И Типы.ПометкаУдаления = ЛОЖЬ";
    ЗапросСущности.УстановитьПараметр("Сущность", КорпоративнаяСущность);
    ЗапросСущности.УстановитьПараметр("КодТипа", EntityType);
    Если ЗапросСущности.Выполнить().Пустой() Тогда
        Результат.КодОшибки = "ENTITY_NOT_FOUND_OR_TYPE_MISMATCH";
        Возврат Результат;
    КонецЕсли;

    ТелоДанные = ПолучитьДвоичныеДанныеИзСтроки(
        ТелоСообщенияJSON,
        КодировкаТекста.UTF8
    );
    ХешЗапроса = EOR_Идемпотентность.ВычислитьХешКаноническогоJSON(ТелоДанные);

    PayloadПодтверждения = Новый Структура;
    PayloadПодтверждения.Вставить("RequestMessageId", MessageId);
    PayloadПодтверждения.Вставить("CausationId", MessageId);
    PayloadПодтверждения.Вставить("EntityId", EntityId);
    PayloadПодтверждения.Вставить("SourceSystemInstance", SourceSystemInstance);
    PayloadПодтверждения.Вставить("ERPSourceObjectId", ERPSourceObjectId);
    PayloadПодтверждения.Вставить("EntityType", EntityType);
    PayloadПодтверждения.Вставить("EntityVersion", EntityVersion);
    PayloadПодтверждения.Вставить("Linked", Истина);

    Получатели = Новый Массив;
    Получатели.Добавить(ЭкземплярERP);

    ПараметрыInbox = Новый Структура(
        "MessageId,CausationId,CorrelationId,SourceSystemInstance,EntityType,EventType,SourceObjectId,EntityVersion",
        MessageId,
        CausationId,
        CorrelationId,
        SourceSystemInstance,
        EntityType,
        EventType,
        SourceObjectId,
        EntityVersion
    );

    РезультатОперации = EOR_ТранзакционноеЯдро.LinkSourceObject(
        КорпоративнаяСущность,
        ЭкземплярERP,
        ERPSourceObjectType,
        ERPSourceObjectId,
        ЭкземплярERP,
        "RABBITMQ:" + SourceSystemInstance,
        СериализоватьJSON(InitialSnapshot),
        "Регистрация локального объекта ERP через RabbitMQ",
        CorrelationId,
        Получатели,
        MessageId,
        ХешЗапроса,
        "ERPSourceObjectRegistrationConfirmed",
        "1.0",
        СериализоватьJSON(PayloadПодтверждения),
        ПараметрыInbox
    );

    Если Не РезультатОперации.Успех Тогда
        Результат.КодОшибки = РезультатОперации.КодОшибки;
        Возврат Результат;
    КонецЕсли;

    Результат.Успех = Истина;
    Результат.EntityId = EntityId;

    Если ТипЗнч(РезультатОперации.Данные) = Тип("Структура") Тогда
        Повтор = Ложь;
        Если РезультатОперации.Данные.Свойство("Повтор", Повтор) Тогда
            Результат.Повтор = Повтор;
        КонецЕсли;
    КонецЕсли;

    Возврат Результат;

КонецФункции


Функция СериализоватьJSON(Значение)

    ЗаписьJSON = Новый ЗаписьJSON;
    ЗаписьJSON.УстановитьСтроку();
    ЗаписатьJSON(ЗаписьJSON, Значение);
    Возврат ЗаписьJSON.Закрыть();

КонецФункции

#КонецОбласти
