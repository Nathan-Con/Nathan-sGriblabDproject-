
%% Load all GridLAB-D rec_*.csv files into a struct of timetables
clear, clc, clf, close all;
folderPath = pwd;
files = dir(fullfile(folderPath, 'rec_*.csv'));
if isempty(files)
    error('No rec_*.csv files found in: %s', folderPath);
end

simData = struct();
pat = '^([+-]?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)([+-]\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)?([djir])?$';

for k = 1:numel(files)
    filePath = fullfile(files(k).folder, files(k).name);
    [~, baseName, ~] = fileparts(files(k).name);
    fieldName = matlab.lang.makeValidName(erase(baseName, "rec_"));

    % Read file and skip '#' comment/header lines except '# timestamp'
    txt = fileread(filePath);
    lines = regexp(txt, '\r\n|\n|\r', 'split');

    colNames = {};
    dataLines = {};

    for i = 1:numel(lines)
        line = strtrim(lines{i});
        if strlength(line) == 0
            continue;
        end
        if startsWith(line, "#")
            if startsWith(lower(line), "# timestamp")
                headerBody = strtrim(extractAfter(line, "#"));
                colNames = strtrim(split(headerBody, ","))';
            end
        else
            dataLines{end + 1, 1} = line; %#ok<AGROW>
        end
    end

    if isempty(colNames)
        error('Could not find # timestamp header in %s', files(k).name);
    end

    nRows = numel(dataLines);
    nCols = numel(colNames);
    if nRows == 0
        warning('File %s had no data rows; skipping.', files(k).name);
        continue;
    end

    rawRows = repmat({""}, nRows, nCols);
    for r = 1:nRows
        parts = strtrim(split(dataLines{r}, ","))';
        m = min(numel(parts), nCols);
        rawRows(r, 1:m) = parts(1:m);
    end

    % Parse timestamps (strip trailing timezone token like PDT/PST)
    tsStrings = strtrim(rawRows(:, 1));
    tsClean = regexprep(tsStrings, '\s+[A-Za-z]{2,5}$', '');
    tVec = datetime(tsClean, 'InputFormat', 'yyyy-MM-dd HH:mm:ss');

    % Parse each data column (handling real, rectangular j/i, and polar d/r)
    tblVars = cell(1, nCols - 1);
    varNames = cell(1, nCols - 1);

    for c = 2:nCols
        varNames{c - 1} = matlab.lang.makeValidName(colNames{c});
        strCol = rawRows(:, c);

        vals = NaN(nRows, 1);
        isComplex = false(nRows, 1);
        imagVals = zeros(nRows, 1);

        for i = 1:nRows
            s = strtrim(strCol{i});
            if strlength(s) == 0 || strcmpi(s, "NaN")
                continue;
            end

            tok = regexp(s, pat, 'tokens', 'once');
            if isempty(tok)
                vals(i) = str2double(s);
                continue;
            end

            v1 = str2double(tok{1});
            hasSecond = numel(tok) >= 2 && strlength(tok{2}) > 0;
            hasSuffix = numel(tok) >= 3 && strlength(tok{3}) > 0;

            if ~hasSecond
                vals(i) = v1;
            else
                v2 = str2double(tok{2});
                suffix = "";
                if hasSuffix
                    suffix = lower(string(tok{3}));
                end

                if suffix == "d"
                    isComplex(i) = true;
                    vals(i) = v1 * cosd(v2);
                    imagVals(i) = v1 * sind(v2);
                elseif suffix == "r"
                    isComplex(i) = true;
                    vals(i) = v1 * cos(v2);
                    imagVals(i) = v1 * sin(v2);
                else
                    isComplex(i) = true;
                    vals(i) = v1;
                    imagVals(i) = v2;
                end
            end
        end

        if any(isComplex)
            tblVars{c - 1} = complex(vals, imagVals);
        else
            tblVars{c - 1} = vals;
        end
    end

    simData.(fieldName) = timetable(tblVars{:}, 'RowTimes', tVec, 'VariableNames', varNames);
end

%% Plot transformer load and each house meter load on one figure window
if ~isfield(simData, "xfrmr")
    error("simData.xfrmr not found. Make sure rec_xfrmr.csv is in the folder.");
end

fig = figure('Name', 'Transformer and House Meter Loads', ...
             'NumberTitle', 'off', ...
             'Visible', 'on');
clf(fig);
hold on;

% Transformer real power
xfrmrTime = simData.xfrmr.Time;
if ismember("power_in", simData.xfrmr.Properties.VariableNames)
    xfrmrLoad = real(simData.xfrmr.power_in);
elseif ismember("power_out", simData.xfrmr.Properties.VariableNames)
    xfrmrLoad = real(simData.xfrmr.power_out);
else
    error("No power_in or power_out column found in simData.xfrmr.");
end

plot(xfrmrTime, xfrmrLoad, 'LineWidth', 2.0, 'DisplayName', 'Transformer (power\_in real)');

% Each house meter real power
allFields = string(fieldnames(simData));
meterFields = sort(allFields(startsWith(allFields, "meter_house_")));

if isempty(meterFields)
    warning("No meter_house_* timetables found in simData.");
end

for idx = 1:numel(meterFields)
    mName = meterFields(idx);
    ttMeter = simData.(mName);

    if ismember("measured_real_power", ttMeter.Properties.VariableNames)
        mLoad = real(ttMeter.measured_real_power);
    elseif ismember("measured_power", ttMeter.Properties.VariableNames)
        mLoad = real(ttMeter.measured_power);
    else
        warning("Skipping %s: no measured_real_power or measured_power column.", mName);
        continue;
    end

    prettyLabel = strrep(mName, "_", " ");
    plot(ttMeter.Time, mLoad, 'LineWidth', 1.4, 'LineStyle', '-', 'DisplayName', prettyLabel);
end

hold off;
grid on;
xlabel('Time');
ylabel('Load (Real Power, Watts)');
title('Transformer and House Meter Loads Over Time w/ 37.5 KVA xfrmr');
legend('Location', 'best');
drawnow;


%% Print peak (max) load for transformer and each house meter (in W)
fprintf('\n--- Peak Load Summary (W) ---\n');

[maxXfrmr, idxXfrmr] = max(xfrmrLoad);
tPeakXfrmr = string(xfrmrTime(idxXfrmr), 'yyyy-MM-dd HH:mm:ss');
fprintf('Transformer: Max = %.6g W at %s\n', maxXfrmr, tPeakXfrmr);

for idx = 1:numel(meterFields)
    mName = meterFields(idx);
    ttMeter = simData.(mName);

    if ismember("measured_real_power", ttMeter.Properties.VariableNames)
        mLoad = real(ttMeter.measured_real_power);
    elseif ismember("measured_power", ttMeter.Properties.VariableNames)
        mLoad = real(ttMeter.measured_power);
    else
        continue;
    end

    [maxMeter, idxMeter] = max(mLoad);
    tPeakMeter = string(ttMeter.Time(idxMeter), 'yyyy-MM-dd HH:mm:ss');
    prettyLabel = strrep(mName, "_", " ");
    fprintf('%s: Max = %.6g W at %s\n', prettyLabel, maxMeter, tPeakMeter);
end

%% Dedicated plot: Transformer load vs. sum of all house service meters
sumMeterLoad = [];
sumMeterTime = [];

for idx = 1:numel(meterFields)
    mName = meterFields(idx);
    ttMeter = simData.(mName);

    if ismember("measured_real_power", ttMeter.Properties.VariableNames)
        mLoad = real(ttMeter.measured_real_power);
    elseif ismember("measured_power", ttMeter.Properties.VariableNames)
        mLoad = real(ttMeter.measured_power);
    else
        warning("Skipping %s: no measured_real_power or measured_power column.", mName);
        continue;
    end

    if isempty(sumMeterLoad)
        sumMeterLoad = mLoad;
        sumMeterTime = ttMeter.Time;
    else
        sumMeterLoad = sumMeterLoad + mLoad;
    end
end

if ~isempty(sumMeterLoad)
    figSum = figure('Name', 'Transformer vs. Sum of Service Meters', ...
                    'NumberTitle', 'off', ...
                    'Visible', 'on');
    clf(figSum);
    hold on;

    plot(xfrmrTime, xfrmrLoad, 'LineWidth', 2.0, 'DisplayName', 'Transformer (power\_in real)');
    plot(sumMeterTime, sumMeterLoad, 'LineWidth', 1.8, 'LineStyle', '-', 'Color', 'k', ...
         'DisplayName', 'Sum of All Service Meters');

    hold off;
    grid on;
    xlabel('Time');
    ylabel('Real Power (Watts)');
    title('Transformer Input Real Power vs. Sum of Service Meters w/ 37.5 KVA xfrmr');
    legend('Location', 'best');
    drawnow;
end

%% Calculate, print, and plot Transformer (current_out_A) and House Meter Currents (A)
fprintf('\n--- Calculated Current Summary (A) ---\n');

% 1. Transformer output current (current_out_A)
xTime = [];
iXfrmrMag = [];
xfrmrLabel = "Transformer |I| (current\_out\_A)";

if isfield(simData, "xfrmr")
    ttX = simData.xfrmr;
    xTime = ttX.Time;
    xVars = ttX.Properties.VariableNames;

    if ismember("current_out_A", xVars)
        iXfrmr = ttX.current_out_A;
    elseif ismember("current_in_A", xVars)
        warning("current_out_A not found in simData.xfrmr; falling back to current_in_A.");
        iXfrmr = ttX.current_in_A;
        xfrmrLabel = "Transformer |I| (current\_in\_A fallback)";
    else
        iXfrmr = [];
        warning("No current_out_A or current_in_A column found in simData.xfrmr.");
    end

    if ~isempty(iXfrmr)
        iXfrmrMag = abs(iXfrmr);
        [maxIX, idxIX] = max(iXfrmrMag);
        tMaxIX = string(xTime(idxIX), 'yyyy-MM-dd HH:mm:ss');
        fprintf('Transformer (current_out_A) | Max |I|: %.6g A (at %s)\n', maxIX, tMaxIX);
    end
end

% 2. Calculate each house meter current from power and voltage
meterCurrents = struct();
for idx = 1:numel(meterFields)
    mName = meterFields(idx);
    ttM = simData.(mName);
    vars = ttM.Properties.VariableNames;

    if ismember("measured_power", vars) && any(abs(ttM.measured_power) > 0)
        sMeter = ttM.measured_power;
    elseif ismember("measured_real_power", vars)
        qMeter = zeros(height(ttM), 1);
        if ismember("measured_reactive_power", vars)
            qMeter = real(ttM.measured_reactive_power);
        end
        sMeter = real(ttM.measured_real_power) + 1i * qMeter;
    else
        warning("Skipping %s: no power columns found.", mName);
        continue;
    end

    if ismember("voltage_12", vars) && any(abs(ttM.voltage_12) > 0)
        vRef = ttM.voltage_12;
    elseif ismember("voltage_1", vars) && any(abs(ttM.voltage_1) > 0)
        vRef = ttM.voltage_1;
    else
        warning("Skipping %s: no non-zero voltage found.", mName);
        continue;
    end

    iCalc = conj(sMeter ./ vRef);
    iMag = abs(iCalc);

    meterCurrents.(mName).Time = ttM.Time;
    meterCurrents.(mName).iCalc = iCalc;
    meterCurrents.(mName).iMag = iMag;

    [maxIM, idxIM] = max(iMag);
    tMaxIM = string(ttM.Time(idxIM), 'yyyy-MM-dd HH:mm:ss');
    prettyLabel = strrep(mName, "_", " ");

    recMax = NaN;
    if ismember("current_1", vars)
        recMax = max(abs(ttM.current_1));
    end
    fprintf('%s | Calc Max |I|: %.6g A (at %s) | Recorded current_1 Max: %.6g A\n', ...
        prettyLabel, maxIM, tMaxIM, recMax);
end

% 3. Plot transformer current_out_A and meter current magnitudes in a window
figCur = figure('Name', 'Transformer (current_out_A) and House Meter Currents', ...
                'NumberTitle', 'off', ...
                'Visible', 'on');
clf(figCur);
hold on;

if ~isempty(iXfrmrMag)
    plot(xTime, iXfrmrMag, 'LineWidth', 2.0, 'DisplayName', xfrmrLabel);
end

mCurFields = fieldnames(meterCurrents);
for idx = 1:numel(mCurFields)
    fName = mCurFields{idx};
    prettyLabel = strrep(fName, "_", " ");
    plot(meterCurrents.(fName).Time, meterCurrents.(fName).iMag, ...
         'LineWidth', 1.5, 'LineStyle', '-', 'DisplayName', prettyLabel + " Calc |I|");
end

hold off;
grid on;
xlabel('Time');
ylabel('Current Magnitude (A)');
title('Transformer Output Current (current\_out\_A) and House Meter Currents w/ 37.5 KVA xfrmr');
legend('Location', 'best');
drawnow;

%% Plot Temperature, Actual Load, and Water Demand on separate axes per water heater
allFields = string(fieldnames(simData));
whFields = sort(allFields(startsWith(allFields, "wh_")));

if isempty(whFields)
    warning("No wh_* timetables found in simData.");
end

for idx = 1:numel(whFields)
    wName = whFields(idx);
    ttWh = simData.(wName);
    prettyWh = strrep(wName, "_", " ");

    figWh = figure('Name', sprintf('%s - Temp, Load & Demand', prettyWh), ...
                   'NumberTitle', 'off', ...
                   'Visible', 'on');
    clf(figWh);

    tl = tiledlayout(figWh, 3, 1, 'TileSpacing', 'compact', 'Padding', 'compact');
    title(tl, sprintf('%s: Temperature, Actual Load, and Water Demand', prettyWh));

    % 1. Temperature axis
    ax1 = nexttile(tl, 1);
    if ismember("temperature", ttWh.Properties.VariableNames)
        plot(ax1, ttWh.Time, real(ttWh.temperature), 'LineWidth', 1.6);
    else
        plot(ax1, ttWh.Time, NaN(height(ttWh), 1));
        warning("No 'temperature' column in %s.", wName);
    end
    ylabel(ax1, 'Temp (°F)');
    grid(ax1, 'on');

    % 2. Actual load axis
    ax2 = nexttile(tl, 2);
    if ismember("actual_load", ttWh.Properties.VariableNames)
        plot(ax2, ttWh.Time, real(ttWh.actual_load), 'LineWidth', 1.6);
        ylabel(ax2, 'Actual Load (kW)');
    elseif ismember("power", ttWh.Properties.VariableNames)
        plot(ax2, ttWh.Time, real(ttWh.power), 'LineWidth', 1.6);
        ylabel(ax2, 'Power');
    else
        plot(ax2, ttWh.Time, NaN(height(ttWh), 1));
        ylabel(ax2, 'Actual Load');
        warning("No 'actual_load' or 'power' column in %s.", wName);
    end
    grid(ax2, 'on');

    % 3. Water demand axis
    ax3 = nexttile(tl, 3);
    if ismember("water_demand", ttWh.Properties.VariableNames)
        plot(ax3, ttWh.Time, real(ttWh.water_demand), 'LineWidth', 1.6);
    else
        plot(ax3, ttWh.Time, NaN(height(ttWh), 1));
        warning("No 'water_demand' column in %s.", wName);
    end
    ylabel(ax3, 'Water Demand (gpm)');
    xlabel(ax3, 'Time');
    grid(ax3, 'on');

    linkaxes([ax1, ax2, ax3], 'x');
    drawnow;
end

%% --- Transformer Loading & Overload Check (Task 3) ---
fprintf('\n--- XFRMR Overload Check ---\n');

rated_kVA  = 37.5;                    % change this per candidate rating tested (e.g., 10, 15, 25, 37.5, 50)
s_rated_VA = rated_kVA * 1000;
dt_min     = 1;                     % 60-second recorder interval = 1 minute

% Transformer-input apparent power magnitude in VA
s_in_VA     = abs(ttX.power_in);
loading_pct = (s_in_VA ./ s_rated_VA) * 100;

peak_loading_pct      = max(loading_pct);
is_overloaded         = loading_pct > 100;
overload_duration_min = sum(is_overloaded) * dt_min;

fprintf("Candidate: %.1f kVA | Peak Loading: %.2f%% | Overload Duration: %d min (1-min samples > 100%%)\n", ...
    rated_kVA, peak_loading_pct, overload_duration_min);

% Optional: Plot transformer loading (%) against the 100% nameplate limit
figure;
plot(ttX.Time, loading_pct, "LineWidth", 1.5); hold on;
yline(100, "--r", "100% Nameplate Limit", "LineWidth", 1.2);
grid on;
xlabel("Time");
ylabel("Transformer Loading (% of Rated kVA)");
title(sprintf("Transformer Loading (%.1f kVA Candidate)", rated_kVA));

%% --- Approximate Voltage from Transformer Power and Current ---
s_in = simData.xfrmr.power_in;
i_in = simData.xfrmr.current_in_A;

if ~isnumeric(s_in), s_in = str2double(string(s_in)); end
if ~isnumeric(i_in), i_in = str2double(string(i_in)); end

v_est = abs(s_in) ./ abs(i_in);

[minVest, idxMinV] = min(v_est);
[maxVest, idxMaxV] = max(v_est);

%% --- Percent Deviation from 7200 V Nominal ---
v_nom = 7200;
pct_dev = ((v_est - v_nom) ./ v_nom) * 100;

[minDev, idxMinDev] = min(pct_dev);
[maxDev, idxMaxDev] = max(pct_dev);

fprintf('\n--- Deviation from %.0f V Nominal ---\n', v_nom);
fprintf('Min Deviation: %+.4f%% (%.4f V) at %s\n', ...
    minDev, v_est(idxMinDev), string(simData.xfrmr.Time(idxMinDev), 'yyyy-MM-dd HH:mm:ss'));
fprintf('Max Deviation: %+.4f%% (%.4f V) at %s\n', ...
    maxDev, v_est(idxMaxDev), string(simData.xfrmr.Time(idxMaxDev), 'yyyy-MM-dd HH:mm:ss'));