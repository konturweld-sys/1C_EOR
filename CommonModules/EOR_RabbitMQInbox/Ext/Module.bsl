#Область ПрограммныйИнтерфейс

// Обработчик входящих событий PDM → EOR.
// Дедупликация и фиксация результата выполняются ядром EOR в одной
// бизнес-транзакции через ЖурналИдемпотентностиЗапросов.
Функция ОбработатьСобытиеRabbitMQ(ТелоСообщенияJSON) Экспорт

    Результат = Новый Структура(
        "Успех,КодОшибки,EntityId,Повтор",
        Ложь,
        "",
        "",
        Ложь
    );

    Если ТипЗнч(ТелоСообщенияJSON) <> Тип("Строка")
        Или ПустаяСтрока(ТелоСообщенияJSON) Тогда
        Результат.КодОшибки = "EMPTY_MESSAGE";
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
        Или ТипЗнч(EventType) <> Тип("Строка")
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

    Если EventType <> "RegisterEntityRequested" Тогда
        Результат.КодОшибки = "UNSUPPORTED_EVENT_TYPE";
        Возврат Результат;
    КонецЕсли;

    Если EntityType <> "Nomenclature" Тогда
        Результат.КодОшибки = "UNSUPPORTED_ENTITY_TYPE";
        Возврат Результат;
    КонецЕсли;

    SourceObjectIdИзPayload = "";
    EntityTypeИзPayload = "";
    EntityVersionИзPayload = 0;
    InitialSnapshot = Неопределено;

    Если Не Payload.Свойство("SourceObjectId", SourceObjectIdИзPayload)
        Или Не Payload.Свойство("EntityType", EntityTypeИзPayload)
        Или Не Payload.Свойство("EntityVersion", EntityVersionИзPayload)
        Или Не Payload.Свойство("InitialSnapshot", InitialSnapshot)
        Или ТипЗнч(SourceObjectIdИзPayload) <> Тип("Строка")
        Или ТипЗнч(EntityTypeИзPayload) <> Тип("Строка")
        Или ТипЗнч(EntityVersionИзPayload) <> Тип("Число")
        Или EntityVersion <> 1
        Или EntityVersionИзPayload <> EntityVersion
        Или SourceObjectIdИзPayload <> SourceObjectId
        Или EntityTypeИзPayload <> EntityType
        Или ТипЗнч(InitialSnapshot) <> Тип("Структура") Тогда
        Результат.КодОшибки = "PAYLOAD_MISMATCH";
        Возврат Результат;
    КонецЕсли;

    НаименованиеСущности = "";
    Если Не InitialSnapshot.Свойство("Наименование", НаименованиеСущности)
        Или ТипЗнч(НаименованиеСущности) <> Тип("Строка")
        Или ПустаяСтрока(НаименованиеСущности)
        Или СтрДлина(НаименованиеСущности) > 150 Тогда
        Результат.КодОшибки = "INVALID_ENTITY_NAME";
        Возврат Результат;
    КонецЕсли;

    // Код экземпляра из конверта разрешается только в активную запись EOR.
    ЗапросЭкземпляра = Новый Запрос;
    ЗапросЭкземпляра.Текст =
    "ВЫБРАТЬ ПЕРВЫЕ 1
    |    Экземпляры.Ссылка КАК Ссылка
    |ИЗ
    |    Справочник.ЭкземплярыСистем КАК Экземпляры
    |ГДЕ
    |    Экземпляры.КодЭкземпляра = &КодЭкземпляра
    |    И Экземпляры.Активен = ИСТИНА
    |    И Экземпляры.ПометкаУдаления = ЛОЖЬ";
    ЗапросЭкземпляра.УстановитьПараметр(
        "КодЭкземпляра",
        SourceSystemInstance
    );
    ВыборкаЭкземпляра = ЗапросЭкземпляра.Выполнить().Выбрать();
    Если Не ВыборкаЭкземпляра.Следующий() Тогда
        Результат.КодОшибки = "SOURCE_INSTANCE_NOT_FOUND_OR_INACTIVE";
        Возврат Результат;
    КонецЕсли;
    ЭкземплярСистемы = ВыборкаЭкземпляра.Ссылка;

    // Тип сущности также разрешается по коду, а право владения проверяет ядро.
    ЗапросТипа = Новый Запрос;
    ЗапросТипа.Текст =
    "ВЫБРАТЬ ПЕРВЫЕ 1
    |    Типы.Ссылка КАК Ссылка
    |ИЗ
    |    Справочник.ТипыСущностей КАК Типы
    |ГДЕ
    |    Типы.Код = &Код
    |    И Типы.Активен = ИСТИНА
    |    И Типы.ПометкаУдаления = ЛОЖЬ";
    ЗапросТипа.УстановитьПараметр("Код", EntityType);
    ВыборкаТипа = ЗапросТипа.Выполнить().Выбрать();
    Если Не ВыборкаТипа.Следующий() Тогда
        Результат.КодОшибки = "ENTITY_TYPE_NOT_FOUND_OR_INACTIVE";
        Возврат Результат;
    КонецЕсли;
    ТипСущности = ВыборкаТипа.Ссылка;

    // JCS выполняется до бизнес-транзакции. В журнале идемпотентности
    // сохраняется хеш всего исходного envelope, а не повторно собранного JSON.
    ТелоДанные = ПолучитьДвоичныеДанныеИзСтроки(
        ТелоСообщенияJSON,
        КодировкаТекста.UTF8
    );
    ХешЗапроса =
        EOR_Идемпотентность.ВычислитьХешКаноническогоJSON(ТелоДанные);

    СнимокДанныхJSON = СериализоватьJSON(InitialSnapshot);
    PayloadПодтверждения = Новый Структура;
    PayloadПодтверждения.Вставить("RequestMessageId", MessageId);
    PayloadПодтверждения.Вставить("CausationId", MessageId);
    PayloadПодтверждения.Вставить("SourceSystemInstance", SourceSystemInstance);
    PayloadПодтверждения.Вставить("SourceObjectId", SourceObjectId);
    PayloadПодтверждения.Вставить("EntityType", EntityType);
    PayloadПодтверждения.Вставить("EntityVersion", 1);

    Получатели = Новый Массив;
    Получатели.Добавить(ЭкземплярСистемы);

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

    РезультатОперации = EOR_ТранзакционноеЯдро.RegisterEntity(
        ТипСущности,
        ЭкземплярСистемы,
        SourceObjectId,
        НаименованиеСущности,
        ЭкземплярСистемы,
        "RABBITMQ:" + SourceSystemInstance,
        СнимокДанныхJSON,
        "Первичная регистрация номенклатуры из PDM через RabbitMQ",
        CorrelationId,
        Получатели,
        MessageId,
        ХешЗапроса,
        "EntityRegistrationConfirmed",
        "1.0",
        СериализоватьJSON(PayloadПодтверждения),
        ПараметрыInbox
    );

    Если Не РезультатОперации.Успех Тогда
        Результат.КодОшибки = РезультатОперации.КодОшибки;
        Возврат Результат;
    КонецЕсли;

    КорпоративнаяСущность = РезультатОперации.Данные.КорпоративнаяСущность;
    Результат.Успех = Истина;
    Результат.EntityId = Строка(
        КорпоративнаяСущность.УникальныйИдентификатор()
    );

    Повтор = Ложь;
    Если РезультатОперации.Данные.Свойство("Повтор", Повтор) Тогда
        Результат.Повтор = Повтор;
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
