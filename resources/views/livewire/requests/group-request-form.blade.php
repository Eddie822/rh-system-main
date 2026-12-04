<div class="p-6 space-y-6 bg-white rounded-lg shadow dark:bg-gray-800 dark:text-gray-100">
    <div>
        <h1 class="text-2xl font-semibold">{{ $request ? 'Editar solicitud grupal #'.$request->id : 'Nueva solicitud grupal' }}</h1>
        <p class="mt-2 text-sm text-gray-600 dark:text-gray-300">Incluye empleados de cualquier área, con sus fechas y horas extra. Todas las fechas deben corresponder a la misma semana.</p>
        <p class="mt-1 text-sm text-gray-600 dark:text-gray-300">La solicitud requiere al gerente asignado al supervisor, RH y Gerente de Planta, en cualquier orden. Un rechazo aplica a todo el grupo.</p>
    </div>

    @if (! $hasEmployees)
        <p role="status" class="p-4 text-amber-800 rounded-lg bg-amber-50">No hay empleados registrados. Solicita a administración que importe o registre a los empleados.</p>
    @endif

    <p class="text-sm text-amber-800 dark:text-amber-200">El plazo vence el martes a las 00:00 de la semana siguiente a las horas extra solicitadas. Se avisa desde cinco días antes del vencimiento; una solicitud vencida aún puede aprobarse.</p>

    <form wire:submit="save" class="space-y-6">
        @if ($errors->any())
            <div role="alert" class="p-4 border border-red-300 rounded-lg bg-red-50 dark:bg-red-900/20 dark:border-red-700">
                <p class="font-semibold text-red-700 dark:text-red-300">Corrige los siguientes errores antes de enviar la solicitud:</p>
                <ul class="mt-2 space-y-1 text-sm text-red-600 list-disc list-inside dark:text-red-300">
                    @foreach (array_unique($errors->all()) as $error)
                        <li>{{ $error }}</li>
                    @endforeach
                </ul>
            </div>
        @endif

        <div class="grid gap-4 md:grid-cols-2">
            <div>
                <x-label for="group-line" value="Grupo / Línea" />
                <x-input
                    id="group-line"
                    wire:model="group"
                    maxlength="255"
                    class="w-full mt-1 {{ $errors->has('group') ? '!border-red-500 focus:!border-red-500 focus:!ring-red-500' : '' }}"
                />
                @error('group')
                    <p class="mt-1 text-sm text-red-600 dark:text-red-400">{{ $message }}</p>
                @enderror
            </div>
            <div>
                <x-label for="group-reason" value="Justificación" />
                <x-input
                    id="group-reason"
                    wire:model="reason"
                    maxlength="255"
                    class="w-full mt-1 {{ $errors->has('reason') ? '!border-red-500 focus:!border-red-500 focus:!ring-red-500' : '' }}"
                />
                @error('reason')
                    <p class="mt-1 text-sm text-red-600 dark:text-red-400">{{ $message }}</p>
                @enderror
            </div>
        </div>

        @error('employees')
            <p role="alert" class="p-3 text-sm font-medium text-red-700 border border-red-300 rounded-lg bg-red-50 dark:bg-red-900/20 dark:text-red-300 dark:border-red-700">{{ $message }}</p>
        @enderror

        @foreach ($employees as $index => $employee)
            @php
                $employeeHasErrors = $errors->has("employees.$index.*") || $errors->has("employees.$index.days");
            @endphp
            <fieldset wire:key="employee-{{ $index }}" class="p-4 space-y-4 border rounded-lg {{ $employeeHasErrors ? 'border-red-400 dark:border-red-500' : 'dark:border-gray-600' }}">
                <legend class="px-2 font-semibold {{ $employeeHasErrors ? 'text-red-600 dark:text-red-400' : '' }}">Empleado {{ $index + 1 }}</legend>
                <div class="flex flex-wrap items-start gap-3">
                    <div class="flex-1">
                        <x-label for="employee-{{ $index }}" value="Nómina — Empleado (Trabajador o Supervisor)" />
                        <x-input
                            id="employee-{{ $index }}"
                            type="search"
                            wire:model.live.debounce.300ms="employeeSearch.{{ $index }}"
                            placeholder="Buscar por nombre o nómina"
                            autocomplete="off"
                            maxlength="100"
                            class="w-full mt-1 {{ $errors->has("employees.$index.employee_number") ? '!border-red-500 focus:!border-red-500 focus:!ring-red-500' : '' }}"
                        />
                        @error("employees.$index.employee_number")
                            <p class="mt-1 text-sm text-red-600 dark:text-red-400">{{ $message }}</p>
                        @enderror
                        @if ($selected = $selectedEmployees->get($employee['employee_number']))
                            <p class="mt-2 text-sm font-semibold" role="status">
                                Seleccionado: {{ $selected->employee_number }} — {{ $selected->full_name }}
                                @if ($selected->role === 'supervisor')
                                    <span class="px-1.5 py-0.5 ml-1 text-xs font-medium text-blue-800 bg-blue-100 rounded dark:bg-blue-900 dark:text-blue-200">Supervisor</span>
                                @endif
                            </p>
                        @endif
                        @if (trim($employeeSearch[$index] ?? '') !== '')
                            <ul class="mt-2 border rounded-md divide-y dark:border-gray-600" aria-label="Resultados de empleados">
                                @forelse ($searchResults[$index] as $result)
                                    <li wire:key="result-{{ $index }}-{{ $result->id }}">
                                        <button type="button" wire:click="selectEmployee({{ $index }}, {{ Js::from($result->employee_number) }})" class="w-full px-3 py-2 text-left hover:bg-gray-100 dark:hover:bg-gray-700">
                                            {{ $result->employee_number }} — {{ $result->full_name }}
                                            @if ($result->role === 'supervisor')
                                                <span class="px-1.5 py-0.5 ml-1 text-xs font-medium text-blue-800 bg-blue-100 rounded dark:bg-blue-900 dark:text-blue-200">Supervisor</span>
                                            @endif
                                        </button>
                                    </li>
                                @empty
                                    <li class="px-3 py-2 text-sm" role="status">No se encontraron empleados.</li>
                                @endforelse
                            </ul>
                            <p class="mt-1 text-xs text-gray-500">Se muestran hasta 10 resultados. Escribe más para precisar la búsqueda.</p>
                        @endif

                    </div>
                    @if (count($employees) > 1)
                        <button type="button" data-delete-action="Quitar" data-delete-label="este empleado" onclick="confirmLivewireDeletion(event, this, 'removeEmployee', {{ $index }})" class="px-3 py-2 text-red-600 sm:mt-6">Quitar empleado</button>
                    @endif
                </div>

                @error("employees.$index.days")
                    <p class="text-sm font-medium text-red-600 dark:text-red-400">{{ $message }}</p>
                @enderror

                @foreach ($employee['days'] as $dayIndex => $day)
                    <div wire:key="employee-{{ $index }}-day-{{ $dayIndex }}" class="grid items-start gap-3 sm:grid-cols-3">
                        <div>
                            <x-label for="date-{{ $index }}-{{ $dayIndex }}" value="Fecha" />
                            <x-input
                                id="date-{{ $index }}-{{ $dayIndex }}"
                                type="date"
                                wire:model="employees.{{ $index }}.days.{{ $dayIndex }}.day_date"
                                class="w-full mt-1 {{ $errors->has("employees.$index.days.$dayIndex.day_date") ? '!border-red-500 focus:!border-red-500 focus:!ring-red-500' : '' }}"
                            />
                            @error("employees.$index.days.$dayIndex.day_date")
                                <p class="mt-1 text-sm text-red-600 dark:text-red-400">{{ $message }}</p>
                            @enderror
                        </div>
                        <div>
                            <x-label for="hours-{{ $index }}-{{ $dayIndex }}" value="Horas extra" />
                            <x-input
                                id="hours-{{ $index }}-{{ $dayIndex }}"
                                type="number"
                                min="0.01"
                                max="12"
                                step="0.01"
                                wire:model="employees.{{ $index }}.days.{{ $dayIndex }}.hours"
                                class="w-full mt-1 {{ $errors->has("employees.$index.days.$dayIndex.hours") ? '!border-red-500 focus:!border-red-500 focus:!ring-red-500' : '' }}"
                            />
                            @error("employees.$index.days.$dayIndex.hours")
                                <p class="mt-1 text-sm text-red-600 dark:text-red-400">{{ $message }}</p>
                            @enderror
                        </div>
                        @if (count($employee['days']) > 1)
                            <button type="button" data-delete-action="Quitar" data-delete-label="esta fecha" onclick="confirmLivewireDeletion(event, this, 'removeDay', {{ $index }}, {{ $dayIndex }})" class="px-3 py-2 text-red-600 sm:mt-6">Quitar fecha</button>
                        @endif
                    </div>
                @endforeach
                @if (count($employee['days']) < 7)
                    <button type="button" wire:click="addDay({{ $index }})" class="px-3 py-2 text-blue-700 bg-blue-50 rounded-lg">Agregar fecha</button>
                @endif
            </fieldset>
        @endforeach

        <div class="flex flex-wrap gap-3">
            @if (count($employees) < 100)
                <button type="button" wire:click="addEmployee" class="px-4 py-2 border rounded-lg">Agregar empleado</button>
            @endif
            <button type="submit" wire:loading.attr="disabled" @disabled(! $hasEmployees) class="px-4 py-2 text-white bg-blue-600 rounded-lg disabled:opacity-50">{{ $request ? 'Guardar cambios' : 'Enviar solicitud grupal' }}</button>
            <a href="{{ route('requests.index') }}" class="px-4 py-2 text-gray-600 dark:text-gray-300">Volver a mis solicitudes</a>
        </div>
    </form>
</div>
